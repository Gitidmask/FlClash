import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/providers/network_binding.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart';

class NetworkBindingBanner extends ConsumerWidget {
  const NetworkBindingBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final issue = ref.watch(networkBindingFailureProvider);
    if (issue == null) {
      return const SizedBox.shrink();
    }
    final localizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final tailscaleIssue =
        issue.tailscaleSelectionMissing || issue.tailscaleDialerProxyConflict;
    final message = issue.tailscaleSelectionMissing
        ? localizations.tailscaleInterfaceRequired
        : issue.tailscaleDialerProxyConflict
        ? localizations.tailscaleDialerProxyNotAllowed
        : issue.selectionMissing
        ? localizations.networkInterfaceNotSelected
        : localizations.networkInterfaceUnavailable(
            issue.unavailableNames.join(', '),
          );
    return ColoredBox(
      key: const ValueKey('network-binding-banner'),
      color: colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            GlyphIcon(AppGlyphs.warning, color: colorScheme.onErrorContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    tailscaleIssue
                        ? localizations.tailscale
                        : localizations.interfaceNameMode,
                    style: DefaultTextStyle.of(context).style.copyWith(
                      color: colorScheme.onErrorContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    message,
                    style: DefaultTextStyle.of(
                      context,
                    ).style.copyWith(color: colorScheme.onErrorContainer),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
