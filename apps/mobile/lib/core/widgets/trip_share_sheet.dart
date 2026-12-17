import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_dimensions.dart';
import '../../app/theme/app_typography.dart';
import '../../data/providers/repository_providers.dart';

/// A fragment keeps the bearer token out of the host's document request.
const String trackingSiteBase = 'https://track.arangcada.app';

Uri tripTrackingUri(String token) =>
    Uri.parse('$trackingSiteBase/#t=${Uri.encodeComponent(token)}');

/// Lets a rider send family a live link to their current trip.
///
/// "Share link" opens the phone's own share sheet (Messenger, Viber, SMS,
/// ...); "Copy link" is the fallback for pasting anywhere. [createLink] exists
/// for tests; by default the link comes from the server, which only issues one
/// to the verified rider of an unfinished trip and reuses it on every tap.
void showTripShareSheet(
  BuildContext context, {
  Future<Uri> Function()? createLink,
  Future<void> Function()? revokeLink,
}) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) =>
        _TripShareSheet(createLink: createLink, revokeLink: revokeLink),
  );
}

class _TripShareSheet extends ConsumerStatefulWidget {
  const _TripShareSheet({this.createLink, this.revokeLink});

  final Future<Uri> Function()? createLink;
  final Future<void> Function()? revokeLink;

  @override
  ConsumerState<_TripShareSheet> createState() => _TripShareSheetState();
}

class _TripShareSheetState extends ConsumerState<_TripShareSheet> {
  Uri? _link;
  String? _error;
  bool _copied = false;
  bool _revoking = false;
  bool _stopped = false;
  Future<void> Function()? _revoke;

  @override
  void initState() {
    super.initState();
    _revoke = widget.revokeLink;
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final link = await (widget.createLink ?? _fromServer)().timeout(
        const Duration(seconds: 15),
      );
      if (mounted) setState(() => _link = link);
    } on PostgrestException catch (error) {
      // The server's refusals are written for people ("verify your mobile
      // number before sharing a ride link", "this trip has already ended").
      if (mounted) {
        setState(
          () => _error = switch (error.code) {
            '42501' || '22023' => _sentence(error.message),
            _ => 'Could not create a link. Please try again.',
          },
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Could not create a link. Check your connection and try again.',
        );
      }
    }
  }

  Future<Uri> _fromServer() async {
    final rides = ref.read(liveRideRepositoryProvider);
    final tripId = rides?.activeTrip?['id'] as String?;
    if (rides == null || tripId == null) throw StateError('No live trip');
    _revoke = () => rides.revokeShareLink(tripId);
    return tripTrackingUri(await rides.createShareLink(tripId));
  }

  Future<void> _stopSharing() async {
    final revoke = _revoke;
    if (revoke == null || _revoking) return;
    setState(() => _revoking = true);
    try {
      await revoke().timeout(const Duration(seconds: 15));
      if (!mounted) return;
      setState(() {
        _stopped = true;
        _link = null;
        _error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _revoking = false;
          _error = 'Could not confirm that sharing stopped. Try again.';
        });
      }
    }
  }

  String _sentence(String message) => message.isEmpty
      ? message
      : '${message[0].toUpperCase()}${message.substring(1)}.';

  Future<void> _copy(Uri link) async {
    await Clipboard.setData(ClipboardData(text: link.toString()));
    if (mounted) setState(() => _copied = true);
  }

  Future<void> _share(BuildContext buttonContext, Uri link) async {
    // iPad anchors its share popover to the button that opened it.
    final box = buttonContext.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        text: 'Follow my ArangCada tricycle ride live: $link',
        subject: 'My ArangCada ride',
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final link = _link;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _stopped ? 'Sharing stopped' : 'Share your trip',
              style: AppTypography.displaySm,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              _stopped
                  ? 'Your old link no longer works. You can share a new one at any time during this trip.'
                  : 'Anyone with this link can follow your tricycle until you stop sharing, the trip ends or the link reaches 12 hours.',
              style: AppTypography.bodySm.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            if (_stopped)
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Done'),
              )
            else if (_error != null) ...[
              Text(
                _error!,
                style: AppTypography.bodySm.copyWith(color: AppColors.danger),
              ),
              if (link == null) ...[
                const SizedBox(height: AppSpacing.xs),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _revoking ? null : _load,
                    child: const Text('Try again'),
                  ),
                ),
              ],
            ] else if (link == null)
              const Text('Creating your link…', style: AppTypography.bodySm),
            if (link != null) ...[
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.sm,
                ),
                decoration: BoxDecoration(
                  color: AppColors.inputFill,
                  borderRadius: BorderRadius.circular(AppRadii.input),
                  border: Border.all(color: AppColors.border),
                ),
                child: SelectableText(
                  link.toString(),
                  style: AppTypography.bodySm,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Builder(
                builder: (buttonContext) => FilledButton.icon(
                  onPressed: _revoking
                      ? null
                      : () => _share(buttonContext, link),
                  icon: const Icon(Icons.share_outlined),
                  label: const Text('Share link'),
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              OutlinedButton.icon(
                onPressed: _revoking ? null : () => _copy(link),
                icon: Icon(_copied ? Icons.check : Icons.copy_outlined),
                label: Text(_copied ? 'Link copied' : 'Copy link'),
              ),
              if (_copied) ...[
                const SizedBox(height: AppSpacing.xxs),
                const Text(
                  'Paste it in Messenger, Viber or any chat.',
                  textAlign: TextAlign.center,
                  style: AppTypography.caption,
                ),
              ],
            ],
            if (!_stopped &&
                _revoke != null &&
                (link != null || _error != null))
              TextButton.icon(
                onPressed: _revoking ? null : _stopSharing,
                icon: const Icon(Icons.link_off),
                label: Text(_revoking ? 'Stopping…' : 'Stop sharing'),
              ),
          ],
        ),
      ),
    );
  }
}
