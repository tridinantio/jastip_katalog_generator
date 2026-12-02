import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull;
import 'package:drift_flutter/drift_flutter.dart';
import 'package:excel_community/excel_community.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:jastip_katalog_generator/app/app.dart';
import 'package:jastip_katalog_generator/app/app_dependencies.dart';
import 'package:jastip_katalog_generator/core/database/app_database.dart';
import 'package:jastip_katalog_generator/features/backup/data/services/backup_restore_service_impl.dart';
import 'package:jastip_katalog_generator/features/backup/domain/entities/backup.dart';
import 'package:jastip_katalog_generator/features/backup/domain/services/backup_restore_service.dart';
import 'package:jastip_katalog_generator/features/shopping/data/data_sources/shopping_local_data_source.dart';
import 'package:jastip_katalog_generator/features/shopping/data/services/shopping_checklist_workbook_service_impl.dart';
import 'package:jastip_katalog_generator/features/shopping/domain/entities/shopping_checklist.dart';
import 'package:jastip_katalog_generator/features/shopping/domain/services/shopping_checklist_workbook_service.dart';
import 'package:jastip_katalog_generator/features/trip/data/services/trip_excel_export_service_impl.dart';
import 'package:jastip_katalog_generator/features/trip/domain/entities/trip_export_file.dart';
import 'package:jastip_katalog_generator/features/trip/domain/services/trip_export_service.dart';

AppDatabase testDatabase(String name) => AppDatabase.forTesting(
  driftDatabase(
    name: name,
    web: DriftWebOptions(
      sqlite3Wasm: Uri.parse('sqlite3.wasm'),
      driftWorker: Uri.parse('drift_worker.js'),
    ),
  ),
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('upgrade dummy, akhiri, ekspor impor dan restore melalui UI', (
    tester,
  ) async {
    await initializeDateFormatting('id_ID');
    final name = 'jastip_test_${DateTime.now().microsecondsSinceEpoch}';
    var old = testDatabase(name);
    final now = DateTime(2026, 9, 27);
    await old
        .into(old.trips)
        .insert(
          TripsCompanion.insert(
            id: 'trip-a',
            name: 'Trip Dummy',
            currencyCode: 'JPY',
            currencyName: 'Yen',
            currencySymbol: '¥',
            rateMicros: const Value(110000000),
            isActive: const Value(true),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await old
        .into(old.trips)
        .insert(
          TripsCompanion.insert(
            id: 'trip-b',
            name: 'Trip Lain',
            currencyCode: 'USD',
            currencyName: 'Dollar',
            currencySymbol: r'$',
            createdAt: now,
            updatedAt: now,
          ),
        );
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
    );
    await old
        .into(old.products)
        .insert(
          ProductsCompanion.insert(
            id: 'product-a',
            tripId: 'trip-a',
            name: 'Matcha Dummy',
            originalPriceMinor: 10000,
            sellingPriceIdr: 13000,
            imageBytes: png,
            thumbnailBytes: png,
            imageMimeType: 'image/png',
            createdAt: now,
            updatedAt: now,
          ),
        );
    await old
        .into(old.products)
        .insert(
          ProductsCompanion.insert(
            id: 'product-b',
            tripId: 'trip-b',
            name: 'Produk Lain',
            originalPriceMinor: 10000,
            sellingPriceIdr: 13000,
            imageBytes: png,
            thumbnailBytes: png,
            imageMimeType: 'image/png',
            createdAt: now,
            updatedAt: now,
          ),
        );
    final legacy = ShoppingLocalDataSource(old);
    await legacy.insertRequest(
      id: 'request-a',
      tripId: 'trip-a',
      productId: 'product-a',
      buyerName: 'Rina Dummy',
      quantity: 2,
      note: 'Titipan dummy',
      createdAt: now,
      updatedAt: now,
    );
    await legacy.insertRequest(
      id: 'request-b',
      tripId: 'trip-b',
      productId: 'product-b',
      buyerName: 'Dina Dummy',
      quantity: 1,
      note: '',
      createdAt: now,
      updatedAt: now,
    );
    await old.customStatement('DROP TRIGGER buyer_after_insert');
    await old.customStatement('DROP TRIGGER buyer_after_update');
    await old.customStatement('DROP TABLE trip_buyers');
    await old.customStatement('DROP TABLE jastip_reports');
    await old.customStatement('DROP TABLE jastip_sessions');
    await old.customStatement('PRAGMA user_version = 5');
    await old.close();
    final db = testDatabase(name);
    addTearDown(db.close);
    final base = AppDependencies.create(database: db);
    final source = base.shoppingLocalDataSource!;
    expect(await source.getBuyerNames('trip-a'), ['Rina Dummy']);
    expect(await source.getBuyerNames('trip-b'), ['Dina Dummy']);
    final backup = _Backup(db, source);
    final checklist = _Checklist(db);
    final tripSharer = _TripSharer();
    final deps = AppDependencies(
      database: db,
      tripRepository: base.tripRepository,
      exchangeRateRepository: base.exchangeRateRepository,
      productRepository: base.productRepository,
      imagePicker: base.imagePicker,
      locationService: base.locationService,
      catalogExportService: base.catalogExportService,
      tripExportService: TripExcelExportServiceImpl(db, tripSharer),
      shoppingRepository: base.shoppingRepository,
      shoppingLocalDataSource: source,
      shoppingChecklistWorkbookService: checklist,
      backupRestoreService: backup,
    );
    await tester.pumpWidget(JastipApp(dependencies: deps));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('Trip Dummy'), findsWidgets);
    Future<void> tapVisible(String text) async {
      final finder = find.text(text).hitTestable();
      await tester.scrollUntilVisible(
        finder,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(finder.first);
      await tester.pumpAndSettle(const Duration(milliseconds: 250));
    }

    await tapVisible('Ekspor Excel');
    expect(checklist.bytes, isNotNull);
    await tapVisible('Impor checklist');
    expect(
      (await source.watchTripRequests('trip-a').first).single.isPurchased,
      true,
    );
    await backup.createAndShare();
    final beforeEnd = backup.candidate!;
    await tapVisible('Akhiri jastip');
    expect(find.text('Akhiri jastip?'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Akhiri jastip'),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(await source.watchTripRequests('trip-a').first, isEmpty);
    expect(await source.watchTripRequests('trip-b').first, hasLength(1));
    expect(await source.getBuyerNames('trip-a'), ['Rina Dummy']);
    await tapVisible('Riwayat jastip');
    expect(find.text('Trip Dummy'), findsWidgets);
    await tester.tap(find.text('Trip Dummy').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Matcha Dummy'), findsWidgets);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pengaturan').last);
    await tester.pumpAndSettle();
    await tapVisible('Export ke Excel');
    final exported = Excel.decodeBytes(tripSharer.file!.bytes);
    expect(
      exported['Daftar Pembeli']
          .cell(CellIndex.indexByString('A2'))
          .value
          .toString(),
      'Rina Dummy',
    );
    expect(
      exported['Riwayat Jastip']
          .cell(CellIndex.indexByString('D2'))
          .value
          .toString(),
      'Rina Dummy',
    );
    await tapVisible('Backup');
    expect(backup.file, isNotNull);
    expect(backup.candidate, isNotNull);
    backup.candidate = beforeEnd;
    await tapVisible('Restore');
    expect(find.text('Restore backup?'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Restore'),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(await source.getBuyerNames('trip-a'), ['Rina Dummy']);
    expect(await source.getReports('trip-a'), isEmpty);
    expect(
      (await source.watchTripRequests('trip-a').first).single.isPurchased,
      true,
    );
    expect(await source.watchTripRequests('trip-b').first, hasLength(1));
    expect(await db.select(db.products).get(), hasLength(2));
    await tester.tap(find.text('Trip').last);
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.textContaining('2 dari 2 pcs terbeli'), findsOneWidget);
  });
}

class _TripSharer implements TripExportFileSharer {
  TripExportFile? file;
  @override
  Future<void> share(TripExportFile file) async => this.file = file;
}

class _Backup implements BackupRestoreService, BackupFileSharer {
  _Backup(AppDatabase db, ShoppingLocalDataSource source) {
    service = BackupRestoreServiceImpl(
      db,
      this,
      onRestored: source.refreshAfterRestore,
    );
  }
  late final BackupRestoreServiceImpl service;
  BackupShareFile? file;
  BackupCandidate? candidate;
  @override
  Future<void> share(BackupShareFile file) async => this.file = file;
  @override
  Future<BackupResult> createAndShare() async {
    final result = await service.createAndShare();
    candidate = BackupCandidate(
      fileName: result.fileName,
      bytes: file!.bytes,
      summary: result.summary,
    );
    return result;
  }

  @override
  Future<BackupCandidate?> pickBackup() async => candidate;
  @override
  Future<void> restore(BackupCandidate candidate) => service.restore(candidate);
}

class _Checklist
    implements ShoppingChecklistWorkbookService, ShoppingChecklistFileSharer {
  _Checklist(AppDatabase db) {
    service = ShoppingChecklistWorkbookServiceImpl(this, db);
  }
  late final ShoppingChecklistWorkbookServiceImpl service;
  Uint8List? bytes;
  @override
  Future<void> share(String fileName, Uint8List bytes) async =>
      this.bytes = bytes;
  @override
  Future<void> export(ShoppingChecklist checklist) => service.export(checklist);
  @override
  Future<ShoppingChecklistImportResult> importChecklist(String tripId) async {
    final workbook = Excel.decodeBytes(bytes!);
    workbook['Daftar Belanja']
        .cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: 5))
        .value = TextCellValue(
      'Terbeli',
    );
    return service.parseImport(Uint8List.fromList(workbook.encode()!), tripId);
  }
}
