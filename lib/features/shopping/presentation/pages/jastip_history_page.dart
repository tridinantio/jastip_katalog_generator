import 'package:flutter/material.dart';

import '../../../../core/formatters/app_formatters.dart';
import '../../../trip/domain/entities/trip.dart';
import '../../data/data_sources/shopping_local_data_source.dart';

class JastipHistoryPage extends StatelessWidget {
  const JastipHistoryPage({
    super.key,
    required this.trip,
    required this.source,
  });
  final Trip trip;
  final ShoppingLocalDataSource source;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Riwayat jastip')),
    body: FutureBuilder<List<Map<String, dynamic>>>(
      future: source.getReports(trip.id),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text('Riwayat gagal dimuat: ${snapshot.error}'));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final reports = snapshot.data!;
        if (reports.isEmpty) {
          return const Center(child: Text('Belum ada jastip yang diakhiri.'));
        }
        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: reports.length,
          itemBuilder: (context, index) {
            final report = reports[index];
            final items = (report['items'] as List)
                .cast<Map<String, dynamic>>();
            final quantity = items.fold<int>(
              0,
              (sum, item) => sum + (item['quantity'] as int),
            );
            final purchased = items
                .where((item) => item['purchased'] == true)
                .fold<int>(0, (sum, item) => sum + (item['quantity'] as int));
            final buyers = items
                .map((item) => (item['buyer'] as String).trim().toLowerCase())
                .toSet()
                .length;
            return Card(
              child: ListTile(
                title: Text(report['tripName'] as String),
                subtitle: Text(
                  '${formatShortDate(DateTime.parse(report['endedAt'] as String))} · $quantity pcs · $buyers pembeli\n$purchased terbeli · ${quantity - purchased} belum terbeli',
                ),
                isThreeLine: true,
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => _ReportPage(report: report),
                  ),
                ),
              ),
            );
          },
        );
      },
    ),
  );
}

class _ReportPage extends StatelessWidget {
  const _ReportPage({required this.report});
  final Map<String, dynamic> report;

  @override
  Widget build(BuildContext context) {
    final items = (report['items'] as List).cast<Map<String, dynamic>>();
    final total = items.fold<int>(
      0,
      (sum, item) =>
          sum + (item['sellingPriceIdr'] as int) * (item['quantity'] as int),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Laporan jastip')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            report['tripName'] as String,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          Text(
            'Diakhiri ${formatShortDate(DateTime.parse(report['endedAt'] as String))}',
          ),
          const SizedBox(height: 16),
          Text(
            'Total nilai titipan ${formatIdr(total)}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const Text('Nilai berdasarkan harga produk saat jastip diakhiri.'),
          const SizedBox(height: 12),
          ...items.map(
            (item) => Card(
              child: ListTile(
                title: Text('${item['product']} · ${item['quantity']} pcs'),
                subtitle: Text(
                  '${item['buyer']} · ${item['purchased'] == true ? 'Terbeli' : 'Belum terbeli'}\n${formatIdr(item['sellingPriceIdr'] as int)} per pcs${(item['note'] as String).isEmpty ? '' : '\nCatatan: ${item['note']}'}',
                ),
                isThreeLine: true,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
