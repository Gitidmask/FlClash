import 'package:fl_clash/common/network.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class NetworkBindingCheck {
  final bool selectionMissing;
  final List<String> unavailableNames;

  const NetworkBindingCheck({
    this.selectionMissing = false,
    this.unavailableNames = const [],
  });

  bool get isHealthy => !selectionMissing && unavailableNames.isEmpty;
}

class NetworkBindingIssue {
  final bool selectionMissing;
  final List<String> unavailableNames;

  const NetworkBindingIssue.unavailable(this.unavailableNames)
    : selectionMissing = false;

  const NetworkBindingIssue.notSelected()
    : selectionMissing = true,
      unavailableNames = const [];
}

List<String> requiredNetworkInterfaceNames({
  required PatchClashConfig config,
  required TailscaleProps tailscale,
}) {
  final names = <String>{};
  if (config.interfaceNameMode == InterfaceNameMode.custom) {
    final interfaceName = config.interfaceName.trim();
    if (interfaceName.isNotEmpty) {
      names.add(interfaceName);
    }
  }
  if (tailscale.enabled) {
    final interfaceName = tailscale.interfaceName.trim();
    if (interfaceName.isNotEmpty) {
      names.add(interfaceName);
    }
  }
  return names.toList(growable: false);
}

Future<NetworkBindingCheck> checkNetworkBinding({
  required PatchClashConfig config,
  required TailscaleProps tailscale,
}) async {
  if (config.interfaceNameMode == InterfaceNameMode.custom &&
      config.interfaceName.trim().isEmpty) {
    return const NetworkBindingCheck(selectionMissing: true);
  }
  final requiredNames = requiredNetworkInterfaceNames(
    config: config,
    tailscale: tailscale,
  );
  if (requiredNames.isEmpty) {
    return const NetworkBindingCheck();
  }
  final interfaces = await getNetworkInterfaces();
  final availableNames = {for (final interface in interfaces) interface.name};
  return NetworkBindingCheck(
    unavailableNames: [
      for (final name in requiredNames)
        if (!availableNames.contains(name)) name,
    ],
  );
}

class NetworkBindingFailureNotifier extends Notifier<NetworkBindingIssue?> {
  @override
  NetworkBindingIssue? build() => null;

  void show(NetworkBindingIssue issue) {
    state = issue;
  }

  void clear() {
    state = null;
  }
}

final networkBindingFailureProvider =
    NotifierProvider<NetworkBindingFailureNotifier, NetworkBindingIssue?>(
      NetworkBindingFailureNotifier.new,
    );
