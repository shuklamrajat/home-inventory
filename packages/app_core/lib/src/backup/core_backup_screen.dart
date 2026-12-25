import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../settings/settings.dart';
import '../export/export_service.dart';
import '../ui/brand.dart';
import '../ui/motion.dart';
import '../ui/panels.dart';
import 'core_backup.dart';

/// Lets the person pick a backup file. Swapped out in tests.
final coreBackupPickerProvider = Provider<Future<Uint8List?> Function()>((ref) {
  return () async {
    final files = await FilePicker.pickFiles(dialogTitle: 'Choose a backup file');
    if (files.isEmpty) return null;
    return files.first.readAsBytes();
  };
});

final _backupListProvider = FutureProvider.autoDispose<List<CoreBackupFile>>((ref) async {
  final b = ref.watch(coreBackupProvider);
  return b == null ? const [] : b.list();
});

String _when(DateTime t, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(t.year, t.month, t.day);
  final d = today.difference(day).inDays;
  final time = DateFormat.jm().format(t);
  if (d == 0) return 'Today, $time';
  if (d == 1) return 'Yesterday, $time';
  if (d < 7) return '${DateFormat.EEEE().format(t)}, $time';
  return DateFormat('d MMM yyyy, ').format(t) + time;
}

String _kindLabel(CoreBackupKind k) => switch (k) {
  CoreBackupKind.auto => 'Daily automatic backup',
  CoreBackupKind.safety => 'Copy saved before a restore',
  CoreBackupKind.manual => 'Backup you saved',
};

/// The Settings row that opens [CoreBackupScreen]. Shows nothing when the
/// app has no backup service.
class CoreBackupTile extends ConsumerWidget {
  const CoreBackupTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(coreBackupProvider) == null) return const SizedBox.shrink();
    return ListTile(
      key: const Key('settings-backup'),
      leading: const Icon(Icons.cloud_upload_outlined),
      title: const Text('Backup and restore'),
      subtitle: const Text('Save a copy of everything, or bring one back'),
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CoreBackupScreen())),
    );
  }
}

class CoreBackupScreen extends ConsumerStatefulWidget {
  const CoreBackupScreen({super.key});

  @override
  ConsumerState<CoreBackupScreen> createState() => _CoreBackupScreenState();
}

class _CoreBackupScreenState extends ConsumerState<CoreBackupScreen> {
  bool _busy = false;

  CoreBackup get _svc => ref.read(coreBackupProvider)!;

  void _snack(String text) {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text, key: const Key('backup-snack'))));
  }

  Future<void> _run(Future<void> Function() job) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await job();
    } on CoreBackupException catch (e) {
      if (mounted) await _refused(e.message);
    } catch (e) {
      // The share sheet or the file picker failed: say so rather than nothing.
      if (mounted) await _refused('Something went wrong, and nothing in the app was changed. ($e)');
    } finally {
      // The person may have left this screen while the job ran (Back during a
      // restore): the job still finishes, but this screen must not be touched.
      if (mounted) {
        setState(() => _busy = false);
        ref.invalidate(_backupListProvider);
      }
    }
  }

  Future<void> _refused(String why) => showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      key: const Key('restore-refused'),
      icon: const Icon(Icons.error_outline),
      title: const Text('Couldn’t use this backup'),
      content: Text(why, key: const Key('restore-refused-reason')),
      actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
    ),
  );

  Future<void> _saveFile() => _run(() async {
    final appName = ref.read(appConfigProvider).appName;
    final file = await _svc.writeBackup(CoreBackupKind.manual);
    await ref.read(fileSharerProvider).share(file, mimeType: 'application/json', subject: '$appName backup');
    if (mounted) _snack('Backup made. Keep it somewhere off this phone, like Drive, Files or email.');
  });

  Future<void> _restoreBytes(Uint8List bytes) => _run(() async {
    final svc = _svc;
    final preview = svc.inspect(bytes);
    if (!mounted) return;
    final ok = await _confirm(preview);
    if (ok != true || !mounted) return;
    await svc.restore(preview);
    if (mounted) _snack('Restored the backup from ${_when(preview.createdAt, svc.clock())}.');
  });

  Future<bool?> _confirm(CoreBackupPreview b) {
    final theme = Theme.of(context);
    final counts = [
      for (final e in b.counts.entries)
        if (_svc.labels[e.key] case final plural?)
          '${e.value} ${e.value == 1 && plural.endsWith('s') ? plural.substring(0, plural.length - 1) : plural}',
      if (b.fileCount > 0) '${b.fileCount} ${b.fileCount == 1 ? 'photo or receipt' : 'photos and receipts'}',
    ].join(', ');
    return showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('restore-preview'),
        icon: const Icon(Icons.restore),
        title: const Text('Replace everything with this backup?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Made ${_when(b.createdAt, _svc.clock())}${b.appVersion == null ? '' : ' by version ${b.appVersion}'}.',
            ),
            const SizedBox(height: 8),
            Text(
              b.isEmpty ? 'This backup is empty.' : 'It holds $counts.',
              key: const Key('restore-preview-counts'),
              style: b.isEmpty ? TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w700) : null,
            ),
            const SizedBox(height: 8),
            const Text(
              'What is in the app now is replaced. A copy of it is kept on this phone first, so you can go back.',
            ),
          ],
        ),
        actions: [
          TextButton(
            key: const Key('restore-cancel'),
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('restore-confirm'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Replace'),
          ),
        ],
      ),
    );
  }

  Future<void> _pickFile() async {
    final bytes = await ref.read(coreBackupPickerProvider)();
    if (bytes == null) return;
    await _restoreBytes(bytes);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brand = BrandColors.of(context);
    final list = ref.watch(_backupListProvider);
    final now = _svc.clock();
    final latest = list.value?.firstOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('Backup and restore')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Appear(
            child: BrandPanel(
              child: ListTile(
                key: const Key('backup-status'),
                textColor: brand.onBrand,
                iconColor: brand.onBrand,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                leading: Float(
                  amplitude: 3,
                  child: Icon(latest == null ? Icons.shield_outlined : Icons.verified_user_rounded, size: 34),
                ),
                title: Text(
                  latest == null ? 'No backup yet' : 'Last backup',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: Text(
                  latest == null
                      ? 'A copy is made on this phone once a day while you use the app.'
                      : _when(latest.createdAt, now),
                  key: const Key('backup-last'),
                  style: TextStyle(color: brand.onBrand.withValues(alpha: 0.85)),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const Key('backup-save'),
            onPressed: _busy ? null : _saveFile,
            icon: const Icon(Icons.ios_share),
            label: const Text('Save a backup file'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('backup-restore-file'),
            onPressed: _busy ? null : _pickFile,
            icon: const Icon(Icons.folder_open_outlined),
            label: const Text('Restore from a file'),
          ),
          const SizedBox(height: 8),
          Text(
            'Copies on this phone go if the app is deleted. Save a file to Drive, Files or email to keep one safe.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 20),
          Text('On this phone', style: theme.textTheme.titleSmall),
          if ((list.value ?? const []).isEmpty)
            const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('None yet.')),
          for (final b in list.value ?? const <CoreBackupFile>[])
            ListTile(
              key: Key('backup-row-${b.file.uri.pathSegments.last}'),
              contentPadding: EdgeInsets.zero,
              leading: Icon(switch (b.kind) {
                CoreBackupKind.auto => Icons.schedule,
                CoreBackupKind.safety => Icons.shield_outlined,
                CoreBackupKind.manual => Icons.save_outlined,
              }),
              title: Text(_when(b.createdAt, now)),
              subtitle: Text(_kindLabel(b.kind)),
              trailing: TextButton(
                onPressed: _busy ? null : () async => _restoreBytes(await b.file.readAsBytes()),
                child: const Text('Restore'),
              ),
            ),
        ],
      ),
    );
  }
}
