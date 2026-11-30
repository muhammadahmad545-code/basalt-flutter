import 'package:flutter/material.dart';

import '../theme/tokens.dart';
import '../ui/widgets.dart';
import 'github.dart';
import 'updater.dart';

/// Release notes as a person should read them: no "Full Changelog" line, links, compare URLs or
/// markdown markers. Returns an empty string when nothing meaningful is left.
String cleanReleaseNotes(String notes) {
  var s = notes.replaceAll(RegExp(r'\*\*Full Changelog\*\*.*', dotAll: true), '');
  s = s.replaceAll(RegExp(r'Full Changelog:.*', dotAll: true), '');
  s = s.replaceAll(RegExp(r'\[([^\]]*)\]\([^)]*\)'), r'$1');
  s = s.replaceAll(RegExp(r'https?://\S+'), '');
  s = s.replaceAll(RegExp(r'^#+\s*', multiLine: true), '');
  s = s.replaceAll(RegExp(r'\*\*|__|`'), '');
  s = s.replaceAll(RegExp(r'^\s*[-*]\s+', multiLine: true), '• ');
  final lines = s.split('\n').map((l) => l.trimRight()).where((l) => l.trim().isNotEmpty && l.trim() != '•').toList();
  return lines.join('\n').trim();
}

/// Shows nothing unless there is something to say about an update. Put it at the top of the first tab.
class UpdateCard extends StatelessWidget {
  const UpdateCard({super.key, this.showUpToDate = false, this.padding = const EdgeInsets.only(bottom: Gap.md)});

  /// Show the "latest version" state too (used in Settings).
  final bool showUpToDate;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final updater = BasaltUpdater.instance;
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final s = updater.state;
        final p = context.basalt;
        Widget? body;
        Color? border;
        switch (s.phase) {
          case UpdatePhase.idle || UpdatePhase.checking:
            body = null;
          case UpdatePhase.upToDate:
            if (showUpToDate) {
              body = _row(context, Icons.check_circle_rounded, "You're on the latest version", p.success);
            }
          case UpdatePhase.error:
            body = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _row(context, Icons.error_outline_rounded, 'Update problem', p.danger),
                const SizedBox(height: Gap.sm),
                Text(s.message ?? 'Something went wrong.', style: BasaltType.body.copyWith(color: p.textMuted, fontSize: 14)),
                const SizedBox(height: Gap.md),
                Row(
                  children: [
                    if (s.update != null) ...[
                      Expanded(child: BButton(label: 'Retry', onPressed: updater.download, expand: true)),
                      const SizedBox(width: Gap.sm),
                    ],
                    Expanded(child: BButton(label: 'Dismiss', variant: BButtonVariant.secondary, onPressed: updater.dismiss, expand: true)),
                  ],
                ),
              ],
            );
          case UpdatePhase.available:
            final u = s.update!;
            final notes = cleanReleaseNotes(u.notes);
            border = p.accent;
            body = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _row(context, Icons.auto_awesome_rounded, 'Version ${u.version} is available', p.accent),
                const SizedBox(height: Gap.xs),
                Text('You have ${updater.currentVersion} · ${formatBytes(u.sizeBytes)} download', style: BasaltType.caption.copyWith(color: p.textMuted)),
                if (notes.isNotEmpty) ...[
                  const SizedBox(height: Gap.sm),
                  Text(notes, maxLines: 4, overflow: TextOverflow.ellipsis, style: BasaltType.body.copyWith(color: p.textMuted, fontSize: 14)),
                ],
                const SizedBox(height: Gap.md),
                Row(
                  children: [
                    Expanded(child: BButton(label: 'Update', icon: Icons.download_rounded, onPressed: updater.download, expand: true)),
                    const SizedBox(width: Gap.sm),
                    Expanded(child: BButton(label: 'Skip', variant: BButtonVariant.secondary, onPressed: updater.skip, expand: true)),
                  ],
                ),
              ],
            );
          case UpdatePhase.downloading:
            final u = s.update!;
            border = p.accent;
            body = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _row(context, Icons.downloading_rounded, 'Downloading version ${u.version}', p.accent),
                const SizedBox(height: Gap.md),
                BProgressBar(value: s.progress),
                const SizedBox(height: Gap.xs),
                Row(
                  children: [
                    Expanded(child: Text('Downloading… ${(s.progress * 100).round()}%', style: BasaltType.caption.copyWith(color: p.textMuted))),
                    BButton(label: 'Cancel', variant: BButtonVariant.ghost, onPressed: updater.cancel),
                  ],
                ),
                Text(
                  'You can leave the app — the download continues in the background.',
                  style: BasaltType.caption.copyWith(color: p.textFaint),
                ),
              ],
            );
          case UpdatePhase.ready:
            final u = s.update!;
            border = p.accent;
            body = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _row(context, Icons.check_circle_rounded, 'Version ${u.version} is ready to install', p.accent),
                const SizedBox(height: Gap.md),
                if (s.needsPermission)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Gap.sm),
                    child: Text(
                      'Allow this app to install updates in the screen that opened, then come back and tap Install.',
                      style: BasaltType.caption.copyWith(color: p.warning),
                    ),
                  ),
                BButton(label: 'Install update', icon: Icons.download_done_rounded, onPressed: updater.install, expand: true),
              ],
            );
        }
        if (body == null) return const SizedBox.shrink();
        return Padding(padding: padding, child: BCard(borderColor: border, child: body));
      },
    );
  }

  Widget _row(BuildContext context, IconData icon, String text, Color color) {
    final p = context.basalt;
    return Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: Gap.sm),
        Expanded(child: Text(text, style: BasaltType.bodyStrong.copyWith(color: p.text))),
      ],
    );
  }
}

/// Settings block, the same in every Basalt app: "Check for updates" with the installed version and
/// size, a Check button, and the status card underneath.
class UpdatesSection extends StatelessWidget {
  const UpdatesSection({super.key, this.title = 'Updates'});

  final String title;

  @override
  Widget build(BuildContext context) {
    final updater = BasaltUpdater.instance;
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final checking = updater.state.phase == UpdatePhase.checking;
        final version = updater.currentVersion.isEmpty ? '—' : updater.currentVersion;
        final size = updater.installedBytes > 0 ? ' · ${formatBytes(updater.installedBytes)}' : '';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            BGroup(
              title: title,
              children: [
                BListRow(
                  icon: Icons.system_update_rounded,
                  title: 'Check for updates',
                  maxTitleLines: 2,
                  subtitle: 'Version $version$size',
                  trailing: BButton(
                    compact: true,
                    label: 'Check',
                    icon: Icons.refresh_rounded,
                    variant: BButtonVariant.secondary,
                    busy: checking,
                    onPressed: () => updater.check(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Gap.md),
            const UpdateCard(showUpToDate: true, padding: EdgeInsets.zero),
          ],
        );
      },
    );
  }
}
