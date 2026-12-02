import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jastip_katalog_generator/core/database/app_database.dart';
import 'package:jastip_katalog_generator/features/backup/data/services/backup_restore_service_impl.dart';
import 'package:jastip_katalog_generator/features/backup/domain/entities/backup.dart';
import 'package:jastip_katalog_generator/features/backup/domain/services/backup_restore_service.dart';
import 'package:jastip_katalog_generator/features/shopping/data/data_sources/shopping_local_data_source.dart';
import 'package:jastip_katalog_generator/features/shopping/data/services/shopping_checklist_workbook_service_impl.dart';
import 'package:jastip_katalog_generator/features/shopping/domain/entities/shopping_checklist.dart';

Future<void> seed(AppDatabase db, String trip, String buyer) async {
  final now = DateTime(2026, 12, 2);
  await db
      .into(db.trips)
      .insert(
        TripsCompanion.insert(
          id: trip,
          name: trip,
          currencyCode: 'JPY',
          currencyName: 'Yen',
          currencySymbol: '¥',
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db
      .into(db.products)
      .insert(
        ProductsCompanion.insert(
          id: 'p$trip',
          tripId: trip,
          name: 'Matcha',
          originalPriceMinor: 10000,
          sellingPriceIdr: 20000,
          imageBytes: Uint8List(0),
          thumbnailBytes: Uint8List(0),
          imageMimeType: 'image/png',
          createdAt: now,
          updatedAt: now,
        ),
      );
  await ShoppingLocalDataSource(db).insertRequest(
    id: 'r$trip',
    tripId: trip,
    productId: 'p$trip',
    buyerName: buyer,
    quantity: 2,
    note: 'Merah',
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  test(
    'gagal menyimpan laporan tidak menghapus titipan atau pembeli',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seed(db, 'a', 'Rina');
      await db.customStatement(
        '''CREATE TRIGGER fail_report BEFORE INSERT ON jastip_reports
      BEGIN SELECT RAISE(ABORT, 'simulated write failure'); END''',
      );
      final source = ShoppingLocalDataSource(db);
      await expectLater(source.endJastip('a'), throwsA(anything));
      expect(await source.watchTripRequests('a').first, hasLength(1));
      expect(await source.getBuyerNames('a'), ['Rina']);
      expect(await source.getReports('a'), isEmpty);
      expect(
        await db.customSelect('SELECT * FROM jastip_sessions').get(),
        isEmpty,
      );
    },
  );
  test(
    'impor checklist gagal dibatalkan seluruhnya dan periode lama ditolak',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seed(db, 'a', 'Rina');
      final source = ShoppingLocalDataSource(db);
      await expectLater(
        source.applyChecklist('a', const [
          ShoppingChecklistUpdate(productId: 'pa', isPurchased: true),
          ShoppingChecklistUpdate(productId: 'missing', isPurchased: true),
        ], ''),
        throwsStateError,
      );
      expect(
        (await source.watchTripRequests('a').first).single.isPurchased,
        false,
      );
      await source.endJastip('a');
      await source.insertRequest(
        id: 'next',
        tripId: 'a',
        productId: 'pa',
        buyerName: 'Rina',
        quantity: 1,
        note: '',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      await expectLater(
        source.applyChecklist('a', const [
          ShoppingChecklistUpdate(productId: 'pa', isPurchased: true),
        ], ''),
        throwsStateError,
      );
      expect(
        (await source.watchTripRequests('a').first).single.isPurchased,
        false,
      );
      final token =
          (await db
                  .customSelect(
                    'SELECT token FROM jastip_sessions WHERE trip_id = ?',
                    variables: [const Variable<String>('a')],
                  )
                  .getSingle())
              .read<String>('token');
      await source.applyChecklist('a', const [
        ShoppingChecklistUpdate(productId: 'pa', isPurchased: true),
      ], token);
      expect(
        (await source.watchTripRequests('a').first).single.isPurchased,
        true,
      );
    },
  );
  test(
    'checklist periode lama ditolak, ekspor periode baru dapat diimpor',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seed(db, 'a', 'Rina');
      final sharer = _ChecklistSharer();
      final service = ShoppingChecklistWorkbookServiceImpl(sharer, db);
      final checklist = ShoppingChecklist(
        tripId: 'a',
        tripName: 'Japan',
        items: [
          ShoppingChecklistItem(
            productId: 'pa',
            name: 'Matcha',
            category: '',
            quantity: 2,
            thumbnailBytes: Uint8List(0),
            status: ShoppingChecklistStatus.pending,
          ),
        ],
      );
      await service.export(checklist);
      final old = sharer.bytes!;
      await ShoppingLocalDataSource(db).endJastip('a');
      final row = await db
          .customSelect(
            'SELECT token FROM jastip_sessions WHERE trip_id = ?',
            variables: [const Variable<String>('a')],
          )
          .getSingle();
      final token = row.read<String>('token');
      expect(
        () => service.parseImport(old, 'a', sessionToken: token),
        throwsFormatException,
      );
      await service.export(checklist);
      expect(
        service.parseImport(sharer.bytes!, 'a', sessionToken: token).updates,
        isEmpty,
      );
      expect(
        () => service.parseImport(sharer.bytes!, 'a'),
        throwsFormatException,
      );
    },
  );
  test('backup memulihkan pembeli, laporan dan penanda periode', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await seed(db, 'a', 'Rina');
    await (db.update(db.trips)..where((t) => t.id.equals('a'))).write(
      const TripsCompanion(isActive: Value(true)),
    );
    final source = ShoppingLocalDataSource(db);
    await source.endJastip('a');
    final sharer = _BackupSharer();
    final service = BackupRestoreServiceImpl(db, sharer);
    final result = await service.createAndShare();
    await db.customStatement('DELETE FROM trip_buyers');
    await db.customStatement('DELETE FROM jastip_reports');
    await db.customStatement('DELETE FROM jastip_sessions');
    await service.restore(
      BackupCandidate(
        fileName: result.fileName,
        bytes: sharer.file!.bytes,
        summary: result.summary,
      ),
    );
    expect(await source.getBuyerNames('a'), ['Rina']);
    expect(await source.getReports('a'), hasLength(1));
    expect(
      await db.customSelect('SELECT * FROM jastip_sessions').get(),
      hasLength(1),
    );
  });
  test('mengarsipkan trip terpilih dan mempertahankan pembeli, produk dan trip lain', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await seed(db, 'a', 'Rina');
    await seed(db, 'b', 'Dina');
    final source = ShoppingLocalDataSource(db);
    expect(await source.watchTripRequests('a').first, hasLength(1));
    await source.endJastip('a');
    expect(await source.watchTripRequests('a').first, isEmpty);
    expect(await source.getBuyerNames('a'), ['Rina']);
    expect(await source.getBuyerNames('b'), ['Dina']);
    expect(await source.watchTripRequests('b').first, hasLength(1));
    expect(await db.select(db.products).get(), hasLength(2));
    final report = (await source.getReports('a')).single;
    final item = (report['items'] as List).single as Map;
    expect(item['buyer'], 'Rina');
    expect(item['product'], 'Matcha');
    expect(item['quantity'], 2);
    expect(item['note'], 'Merah');
    expect(item['sellingPriceIdr'], 20000);
    expect(await source.getReports('b'), isEmpty);
    await expectLater(source.endJastip('a'), throwsStateError);
    expect(await source.getReports('a'), hasLength(1));
  });

  test('migrasi versi 5 menyimpan nama pembeli yang sudah ada', () async {
    final dir = await Directory.systemTemp.createTemp('jastip_migration_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/test.sqlite');
    var db = AppDatabase.forTesting(NativeDatabase(file));
    await seed(db, 'a', 'Rina');
    await seed(db, 'b', 'Dina');
    final sourceBefore = ShoppingLocalDataSource(db);
    await sourceBefore.insertRequest(
      id: 'second-a',
      tripId: 'a',
      productId: 'pa',
      buyerName: '  Rina  ',
      quantity: 3,
      note: 'Khusus',
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 1),
    );
    await sourceBefore.updatePurchaseStatus('ra', true, DateTime(2026, 12, 2));
    await db
        .into(db.generatedAssets)
        .insert(
          GeneratedAssetsCompanion.insert(
            id: 'asset-a',
            productId: 'pa',
            pngBytes: Uint8List.fromList([1, 2, 3]),
            backgroundColor: 123,
            createdAt: DateTime(2026, 12, 1),
          ),
        );
    final tripsBefore = await db.select(db.trips).get();
    final productsBefore = await db.select(db.products).get();
    final requestsBefore = await sourceBefore.watchTripRequests('a').first;
    await db.customStatement('DROP TRIGGER buyer_after_insert');
    await db.customStatement('DROP TRIGGER buyer_after_update');
    await db.customStatement('DROP TABLE trip_buyers');
    await db.customStatement('DROP TABLE jastip_reports');
    await db.customStatement('DROP TABLE jastip_sessions');
    await db.customStatement('PRAGMA user_version = 5');
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(() => db.close());
    final source = ShoppingLocalDataSource(db);
    expect(await source.getBuyerNames('a'), ['Rina']);
    expect(await source.getBuyerNames('b'), ['Dina']);
    expect(await db.select(db.trips).get(), tripsBefore);
    expect(await db.select(db.products).get(), productsBefore);
    final migratedRequests = await source.watchTripRequests('a').first;
    expect(
      migratedRequests
          .map(
            (r) => [
              r.id,
              r.buyerName,
              r.quantity,
              r.note,
              r.isPurchased,
              r.purchasedAt,
            ],
          )
          .toList(),
      requestsBefore
          .map(
            (r) => [
              r.id,
              r.buyerName,
              r.quantity,
              r.note,
              r.isPurchased,
              r.purchasedAt,
            ],
          )
          .toList(),
    );
    expect(await db.select(db.generatedAssets).get(), hasLength(1));
    await source.endJastip('a');
    expect(await source.getBuyerNames('a'), ['Rina']);
    expect(await source.watchTripRequests('b').first, hasLength(1));
    expect(await source.getReports('a'), hasLength(1));
    await db.close();
    db = AppDatabase.forTesting(NativeDatabase(file));
    final reopened = ShoppingLocalDataSource(db);
    expect(await reopened.getBuyerNames('a'), ['Rina']);
    expect(await reopened.getReports('a'), hasLength(1));
    expect(await reopened.watchTripRequests('a').first, isEmpty);
    expect(await reopened.watchTripRequests('b').first, hasLength(1));
  });
}

class _BackupSharer implements BackupFileSharer {
  BackupShareFile? file;
  @override
  Future<void> share(BackupShareFile file) async => this.file = file;
}

class _ChecklistSharer implements ShoppingChecklistFileSharer {
  Uint8List? bytes;
  @override
  Future<void> share(String fileName, Uint8List value) async => bytes = value;
}
