import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_action_button.dart';
import '../../../shared/widgets/glaze_spinner.dart';
import '../../../shared/widgets/menu_group.dart';
import '../services/sync_engine.dart';
import '../sync_models.dart';
import 'sync_icons.dart';

/// Text drawn small under what it explains.
TextStyle syncNoteStyle(BuildContext context) =>
    TextStyle(fontSize: 13.5, height: 1.4, color: context.cs.onSurfaceVariant);

String syncProviderName(SyncProvider provider) =>
    provider == SyncProvider.dropbox ? 'Dropbox' : 'Google Drive';

/// Title of a [MenuGroup] here, lined up with the rows in the block under it.
class SyncHeading extends StatelessWidget {
  final String title;
  final String? hint;

  const SyncHeading({super.key, required this.title, this.hint});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(32, 16, 32, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: context.cs.primary,
            ),
          ),
        ),
        if (hint != null) ...[
          const SizedBox(height: 4),
          Text(hint!, style: syncNoteStyle(context)),
        ],
      ],
    ),
  );
}

class SyncProviderMark extends StatelessWidget {
  final SyncProvider provider;

  const SyncProviderMark(this.provider, {super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: provider == SyncProvider.dropbox
        ? DropboxIcon(size: 26, color: context.cs.onSurface)
        : GDriveIcon(size: 26, color: context.cs.onSurface),
  );
}

/// The page before an account is connected: what sync does with the data,
/// then the places it can go.
class SyncConnectView extends StatelessWidget {
  /// The account being signed in to, while that runs in the browser.
  final SyncProvider? connecting;

  /// Whether this build carries the sign-in keys of a provider.
  final bool Function(SyncProvider provider) available;
  final ValueChanged<SyncProvider> onConnect;

  const SyncConnectView({
    super.key,
    required this.connecting,
    required this.available,
    required this.onConnect,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Text(
          'sync_intro'.tr(),
          style: TextStyle(
            fontSize: 15,
            height: 1.45,
            color: context.cs.onSurface,
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Text('sync_intro_private'.tr(), style: syncNoteStyle(context)),
      ),
      if (SyncProvider.values.any(available)) ...[
        SyncHeading(title: 'sync_connect_provider'.tr()),
        MenuGroup(
          items: [
            for (final provider in SyncProvider.values) _row(context, provider),
          ],
        ),
      ] else
        // Rows that can never be tapped would only look broken.
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
          child: Text(
            'sync_no_providers_configured'.tr(),
            style: TextStyle(
              fontSize: 15,
              height: 1.45,
              color: context.cs.onSurface,
            ),
          ),
        ),
    ],
  );

  Widget _row(BuildContext context, SyncProvider provider) {
    final offered = available(provider);
    final waiting = connecting == provider;
    final enabled = offered && connecting == null;
    return Semantics(
      button: true,
      enabled: enabled,
      child: InkWell(
        onTap: enabled ? () => onConnect(provider) : null,
        child: Container(
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Opacity(
            opacity: enabled || waiting ? 1 : 0.55,
            child: Row(
              children: [
                SyncProviderMark(provider),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        syncProviderName(provider),
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          color: context.cs.onSurface,
                        ),
                      ),
                      if (waiting || !offered)
                        Text(
                          waiting
                              ? 'sync_connecting_hint'.tr()
                              : 'sync_provider_missing'.tr(),
                          style: syncNoteStyle(context),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                if (waiting)
                  const SizedBox.square(dimension: 20, child: GlazeSpinner())
                else if (offered)
                  Icon(
                    Icons.chevron_right_rounded,
                    color: context.cs.onSurfaceVariant,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Whose account it is and how the sync stands, in one line of words.
class SyncAccountHeader extends StatelessWidget {
  final SyncProvider provider;
  final String? email;
  final String status;
  final bool problem;

  const SyncAccountHeader({
    super.key,
    required this.provider,
    required this.status,
    this.email,
    this.problem = false,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: SyncProviderMark(provider),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                syncProviderName(provider),
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w500,
                  color: context.cs.onSurface,
                ),
              ),
              if (email != null) Text(email!, style: syncNoteStyle(context)),
              const SizedBox(height: 4),
              Semantics(
                liveRegion: true,
                child: Text(
                  status,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.4,
                    color: problem ? context.cs.error : context.cs.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// How far a transfer is. The bar runs without an end until there is a count.
class SyncProgressBar extends StatelessWidget {
  final SyncProgress? progress;

  const SyncProgressBar({super.key, required this.progress});

  @override
  Widget build(BuildContext context) {
    final p = progress;
    final counted = p != null && p.total > 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: counted ? (p.current / p.total).clamp(0.0, 1.0) : null,
              minHeight: 6,
              color: context.cs.primary,
              backgroundColor: context.cs.onSurface.withValues(alpha: 0.1),
            ),
          ),
          if (counted) ...[
            const SizedBox(height: 6),
            Text('${p.current} / ${p.total}', style: syncNoteStyle(context)),
          ],
        ],
      ),
    );
  }
}

/// The engine describes its steps in English, by entry key. This keeps the
/// step and leaves the key out.
String syncPhaseText(String? message) {
  if (message == null) return 'sync_status_syncing'.tr();
  final phase = switch (message) {
    _ when message.startsWith('Pushing') => 'sync_phase_uploading',
    _ when message.startsWith('Pulling') => 'sync_phase_downloading',
    _ when message.startsWith('Building') => 'sync_phase_reading',
    _ when message.startsWith('Checking') => 'sync_phase_checking',
    _ when message.startsWith('Deleting') => 'sync_wiping',
    _ when message.startsWith('Recreating') => 'sync_wiping',
    _ when message.startsWith('Waiting') => 'sync_phase_waiting',
    _ => 'sync_status_syncing',
  };
  return phase.tr();
}

/// One of the two directions by hand, with what it does to which side.
class SyncTransferRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String hint;
  final VoidCallback? onTap;

  const SyncTransferRow({
    super.key,
    required this.icon,
    required this.label,
    required this.hint,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
    child: Row(
      children: [
        Expanded(child: Text(hint, style: syncNoteStyle(context))),
        const SizedBox(width: 12),
        GlazeActionButton(icon: icon, label: label, onTap: onTap),
      ],
    ),
  );
}

/// How many messages pass between two automatic uploads.
class SyncThresholdRow extends StatelessWidget {
  final int count;
  final ValueChanged<int> onChanged;

  const SyncThresholdRow({
    super.key,
    required this.count,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final label = 'sync_every_n'.plural(count);
    Widget step(IconData icon, String tooltip, int? next) => IconButton(
      icon: Icon(icon, size: 20),
      tooltip: tooltip,
      color: context.cs.primary,
      onPressed: next == null ? null : () => onChanged(next),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 4, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: 15, color: context.cs.onSurface),
            ),
          ),
          step(
            Icons.remove_rounded,
            'sync_every_less'.tr(),
            count > 1 ? count - 1 : null,
          ),
          step(
            Icons.add_rounded,
            'sync_every_more'.tr(),
            count < 50 ? count + 1 : null,
          ),
        ],
      ),
    );
  }
}
