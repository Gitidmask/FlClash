import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/providers/network_binding.dart';
import 'package:fl_clash/widgets/network_binding_banner.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  setUpAll(() async {
    loadAppLocalizations(const Locale('en'));
  });

  testWidgets('shows unavailable interfaces until the issue clears', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container
        .read(networkBindingFailureProvider.notifier)
        .show(const NetworkBindingIssue.unavailable(['WLAN']));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const HostApp(home: NetworkBindingBanner()),
      ),
    );
    await tester.pump();

    expect(
      find.byKey(const ValueKey('network-binding-banner')),
      findsOneWidget,
    );
    expect(find.textContaining('WLAN'), findsOneWidget);

    await tester.pump(const Duration(seconds: 30));
    expect(
      find.byKey(const ValueKey('network-binding-banner')),
      findsOneWidget,
    );

    container.read(networkBindingFailureProvider.notifier).clear();
    await tester.pump();

    expect(find.byKey(const ValueKey('network-binding-banner')), findsNothing);
  });

  testWidgets('names a missing selection', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container
        .read(networkBindingFailureProvider.notifier)
        .show(const NetworkBindingIssue.notSelected());

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const HostApp(home: NetworkBindingBanner()),
      ),
    );
    await tester.pump();

    expect(
      find.text(currentAppLocalizations.networkInterfaceNotSelected),
      findsOneWidget,
    );
  });

  testWidgets('asks for a Tailscale interface before starting', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container
        .read(networkBindingFailureProvider.notifier)
        .show(const NetworkBindingIssue.tailscaleNotSelected());

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const HostApp(home: NetworkBindingBanner()),
      ),
    );
    await tester.pump();

    expect(
      find.text(currentAppLocalizations.tailscaleInterfaceRequired),
      findsOneWidget,
    );
  });

  testWidgets('rejects a Tailscale dialer proxy', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container
        .read(networkBindingFailureProvider.notifier)
        .show(const NetworkBindingIssue.tailscaleDialerProxy());

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const HostApp(home: NetworkBindingBanner()),
      ),
    );
    await tester.pump();

    expect(
      find.text(currentAppLocalizations.tailscaleDialerProxyNotAllowed),
      findsOneWidget,
    );
  });
}
