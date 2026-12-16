import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/core/spill.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/tailscale/tailscale.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';
import '../helpers/network_interfaces.dart';

class _TailscaleCore extends CoreHandlerInterface {
  _TailscaleCore({
    this.backendState = 'NeedsLogin',
    this.authUrl = 'https://login.tailscale.test/abc',
    this.online = false,
    this.routes = const [],
    this.peers = const [],
    this.interfaceName = 'WLAN',
    this.pingResults = const {},
    this.pingCompleters = const {},
  });

  final String backendState;
  final String authUrl;
  final bool online;
  final List<String> routes;
  final List<Map<String, Object?>> peers;
  final String interfaceName;
  final Map<String, Map<String, Object?>> pingResults;
  final Map<String, Completer<Object?>> pingCompleters;
  final List<CoreMethod> calls = [];
  final List<String> pingedAddresses = [];

  @override
  Future<CoreLifecycleResult> start() async => const CoreLifecycleResult(
    revision: 1,
    outcome: CoreLifecycleOutcome.applied,
  );

  @override
  Future<CoreLifecycleResult> restart() => start();

  @override
  Future<CoreLifecycleResult> stop() => start();

  @override
  Future<CoreLifecycleResult> close() => start();

  @override
  Future<Object?> invokeMethod({
    required CoreMethod method,
    Object? arguments,
    CoreResultModel? model,
    Duration? timeout,
  }) async {
    calls.add(method);
    return switch (method) {
      CoreMethod.tailscaleStatus => {
        'backend-state': backendState,
        'auth-url': authUrl,
        'hostname': 'flclash-test',
        'control-url': 'https://controlplane.tailscale.com',
        'interface-name': interfaceName,
        'magic-dns-suffix': 'tailnet.ts.net',
        'addresses': <String>[],
        'health': <String>[],
        'online': online,
        'routes': routes,
        'peers': peers,
      },
      CoreMethod.tailscaleLogin || CoreMethod.tailscaleLogout => null,
      _ when method.name == 'tailscalePing' => _ping(arguments),
      _ => null,
    };
  }

  Object? _ping(Object? arguments) {
    final values = Map<String, Object?>.from(arguments as Map? ?? const {});
    final address = values['address'] as String? ?? '';
    pingedAddresses.add(address);
    final completer = pingCompleters[address];
    if (completer != null) {
      return completer.future;
    }
    return pingResults[address];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('tailscale page exposes status control and info sections', (
    tester,
  ) async {
    loadAppLocalizations(const Locale('en'));
    final container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: TailscaleView()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Status'), findsAtLeastNWidgets(1));
    expect(find.text('Control'), findsAtLeastNWidgets(1));
    expect(find.text('Info'), findsAtLeastNWidgets(1));
  });

  testWidgets('control tab edits tailscale and its network interface', (
    tester,
  ) async {
    loadAppLocalizations(const Locale('en'));
    final container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    final lister = listNetworkInterfaces;
    addTearDown(() => listNetworkInterfaces = lister);
    listNetworkInterfaces = ({includeLoopback = false}) async => [
      testNetworkInterface('WLAN', addresses: ['192.168.1.20']),
    ];
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: TailscaleView()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Control').first);
    await tester.pumpAndSettle();

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(container.read(tailscaleSettingProvider).enabled, isTrue);

    await tester.tap(find.text('Interface name'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('WLAN (192.168.1.20)'));
    await tester.pumpAndSettle();

    expect(container.read(tailscaleSettingProvider).interfaceName, 'WLAN');
  });

  testWidgets('global mode warns and switches to rule mode', (tester) async {
    loadAppLocalizations(const Locale('en'));
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        tailscaleSettingProvider.overrideWithBuild(
          (_, _) => const TailscaleProps(enabled: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.global));
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: TailscaleView()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Rule mode is required'), findsOneWidget);

    await tester.tap(find.text('Rule mode is required'));
    await tester.pumpAndSettle();

    expect(container.read(patchClashConfigProvider).mode, Mode.rule);
  });

  testWidgets('status tab reads and logs in through Core', (tester) async {
    loadAppLocalizations(const Locale('en'));
    final core = _TailscaleCore();
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        tailscaleSettingProvider.overrideWithBuild(
          (_, _) => const TailscaleProps(enabled: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: TailscaleView()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Login required'), findsAtLeastNWidgets(1));
    expect(find.text('https://login.tailscale.test/abc'), findsOneWidget);

    await tester.tap(find.text('Log in'));
    await tester.pumpAndSettle();
    expect(core.calls, contains(CoreMethod.tailscaleLogin));
  });

  testWidgets('online status can log out through Core', (tester) async {
    loadAppLocalizations(const Locale('en'));
    final core = _TailscaleCore(
      backendState: 'Running',
      authUrl: '',
      online: true,
    );
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        tailscaleSettingProvider.overrideWithBuild(
          (_, _) => const TailscaleProps(enabled: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: TailscaleView()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Connected'), findsAtLeastNWidgets(1));
    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();
    expect(core.calls, contains(CoreMethod.tailscaleLogout));
  });

  testWidgets('status lists tailscale peers with their connection state', (
    tester,
  ) async {
    loadAppLocalizations(const Locale('en'));
    final core = _TailscaleCore(
      backendState: 'Running',
      authUrl: '',
      online: true,
      peers: const [
        {
          'hostname': 'idmask-pc',
          'os': 'linux',
          'online': true,
          'active': true,
          'direct': true,
          'peer-relay': '',
          'relay': '',
          'relay-name': '',
          'addresses': ['100.64.0.11'],
        },
        {
          'hostname': 'idmask-server',
          'os': 'windows',
          'online': true,
          'active': true,
          'direct': false,
          'peer-relay': '',
          'relay': 'hkg',
          'relay-name': 'Hong Kong',
          'addresses': ['100.64.0.12'],
        },
        {
          'hostname': 'matepad-air',
          'os': 'HarmonyOS',
          'online': false,
          'active': false,
          'direct': false,
          'peer-relay': '',
          'relay': '',
          'relay-name': '',
          'addresses': <String>[],
        },
      ],
    );
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        tailscaleSettingProvider.overrideWithBuild(
          (_, _) => const TailscaleProps(enabled: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: TailscaleView()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Devices'), findsOneWidget);
    expect(find.text('2 online, 3 total'), findsOneWidget);
    expect(find.text('idmask-pc'), findsOneWidget);
    expect(find.text('Linux'), findsOneWidget);
    expect(find.text('Direct'), findsOneWidget);
    expect(find.text('idmask-server'), findsOneWidget);
    expect(find.text('Windows'), findsOneWidget);
    expect(find.text('Relay · Hong Kong'), findsOneWidget);
    expect(find.textContaining('hkg'), findsNothing);
    expect(find.text('matepad-air'), findsOneWidget);
    expect(find.text('Offline'), findsOneWidget);
  });

  testWidgets('status routes fill an empty tailscale route setting', (
    tester,
  ) async {
    loadAppLocalizations(const Locale('en'));
    final core = _TailscaleCore(
      backendState: 'Running',
      authUrl: '',
      online: true,
      routes: ['10.64.173.0/24'],
    );
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        tailscaleSettingProvider.overrideWithBuild(
          (_, _) => const TailscaleProps(enabled: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: TailscaleView()),
      ),
    );
    await tester.pumpAndSettle();

    expect(container.read(tailscaleSettingProvider).routes, ['10.64.173.0/24']);
  });

  testWidgets('status shows peer mode and latency without relay codes', (
    tester,
  ) async {
    loadAppLocalizations(const Locale('zh'));
    final core = _TailscaleCore(
      backendState: 'Running',
      authUrl: '',
      online: true,
      peers: const [
        {
          'hostname': 'active-direct',
          'os': 'windows',
          'online': true,
          'active': true,
          'direct': true,
          'peer-relay': '',
          'relay': '',
          'relay-name': '',
          'addresses': ['100.64.0.11'],
        },
        {
          'hostname': 'active-relay',
          'os': 'linux',
          'online': true,
          'active': true,
          'direct': false,
          'peer-relay': '',
          'relay': 'lax',
          'relay-name': 'Los Angeles',
          'addresses': ['100.64.0.12'],
        },
        {
          'hostname': 'active-peer-relay',
          'os': 'linux',
          'online': true,
          'active': true,
          'direct': false,
          'peer-relay': '203.0.113.1:40000:vni:1',
          'relay': '',
          'relay-name': '',
          'addresses': ['100.64.0.13'],
        },
        {
          'hostname': 'inactive-ping',
          'os': 'windows',
          'online': true,
          'active': false,
          'direct': false,
          'peer-relay': '',
          'relay': 'sfo',
          'relay-name': 'San Francisco',
          'addresses': ['100.64.0.14'],
        },
        {
          'hostname': 'inactive-online',
          'os': 'ios',
          'online': true,
          'active': false,
          'direct': false,
          'peer-relay': '',
          'relay': 'fra',
          'relay-name': 'Frankfurt',
          'addresses': ['100.64.0.15'],
        },
        {
          'hostname': 'offline',
          'os': 'android',
          'online': false,
          'active': false,
          'direct': false,
          'peer-relay': '',
          'relay': '',
          'relay-name': '',
          'addresses': ['100.64.0.16'],
        },
      ],
      pingResults: const {
        '100.64.0.11': {
          'latency-ms': 29,
          'direct': true,
          'peer-relay': '',
          'relay': '',
          'relay-name': '',
        },
        '100.64.0.12': {
          'latency-ms': 1166,
          'direct': false,
          'peer-relay': '',
          'relay': 'lax',
          'relay-name': 'Los Angeles',
        },
        '100.64.0.13': {
          'latency-ms': 45,
          'direct': false,
          'peer-relay': '203.0.113.1:40000:vni:1',
          'relay': '',
          'relay-name': '',
        },
        '100.64.0.14': {
          'latency-ms': 29,
          'direct': true,
          'peer-relay': '',
          'relay': '',
          'relay-name': '',
        },
      },
    );
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        tailscaleSettingProvider.overrideWithBuild(
          (_, _) => const TailscaleProps(enabled: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(locale: Locale('zh'), child: TailscaleView()),
      ),
    );
    await tester.pumpAndSettle();

    expect(core.pingedAddresses, [
      '100.64.0.11',
      '100.64.0.12',
      '100.64.0.13',
      '100.64.0.14',
      '100.64.0.15',
    ]);
    expect(find.text('直连 · 29 ms'), findsNWidgets(2));
    expect(find.text('中继 · 洛杉矶 · 1166 ms'), findsOneWidget);
    expect(find.text('中继 · 45 ms'), findsOneWidget);
    expect(find.text('在线'), findsOneWidget);
    expect(find.text('离线'), findsOneWidget);
    expect(find.textContaining('lax'), findsNothing);
    expect(find.textContaining('sfo'), findsNothing);
    expect(find.textContaining('fra'), findsNothing);
    expect(find.textContaining('203.0.113.1'), findsNothing);

    final direct = find.text('直连 · 29 ms').first;
    final relay = find.text('中继 · 洛杉矶 · 1166 ms');
    final onlineText = find.text('在线');
    final offlineText = find.text('离线');
    expect(
      tester.widget<Text>(direct).style?.color,
      tester.element(direct).colorScheme.success,
    );
    expect(
      tester.widget<Text>(relay).style?.color,
      tester.element(relay).colorScheme.warning,
    );
    expect(
      tester.widget<Text>(onlineText).style?.color,
      tester.element(onlineText).colorScheme.onSurfaceVariant,
    );
    expect(
      tester.widget<Text>(offlineText).style?.color,
      tester.element(offlineText).colorScheme.onSurfaceVariant,
    );
  });

  testWidgets('status probes on entry and every thirty seconds', (
    tester,
  ) async {
    loadAppLocalizations(const Locale('en'));
    const address = '100.64.0.11';
    final pingResults = <String, Map<String, Object?>>{
      address: {
        'latency-ms': 29,
        'direct': true,
        'peer-relay': '',
        'relay': '',
        'relay-name': '',
      },
    };
    final core = _TailscaleCore(
      backendState: 'Running',
      authUrl: '',
      online: true,
      peers: const [
        {
          'hostname': 'idmask-pc',
          'os': 'linux',
          'online': true,
          'active': true,
          'direct': true,
          'peer-relay': '',
          'relay': '',
          'relay-name': '',
          'addresses': [address],
        },
      ],
      pingResults: pingResults,
    );
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        tailscaleSettingProvider.overrideWithBuild(
          (_, _) => const TailscaleProps(enabled: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: TailscaleView()),
      ),
    );
    await tester.pumpAndSettle();

    expect(core.pingedAddresses, [address]);
    expect(find.text('Direct · 29 ms'), findsOneWidget);

    for (var index = 0; index < 5; index++) {
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
    }
    expect(core.pingedAddresses, hasLength(1));

    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(core.pingedAddresses, hasLength(2));

    pingResults.remove(address);
    for (var index = 0; index < 6; index++) {
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
    }
    expect(core.pingedAddresses, hasLength(3));
    expect(find.text('Direct'), findsOneWidget);
    expect(find.text('Direct · 29 ms'), findsNothing);
  });

  testWidgets('leaving status stops probes until it is shown again', (
    tester,
  ) async {
    loadAppLocalizations(const Locale('en'));
    const address = '100.64.0.11';
    final core = _TailscaleCore(
      backendState: 'Running',
      authUrl: '',
      online: true,
      peers: const [
        {
          'hostname': 'idmask-pc',
          'os': 'linux',
          'online': true,
          'active': true,
          'direct': true,
          'peer-relay': '',
          'relay': '',
          'relay-name': '',
          'addresses': [address],
        },
      ],
      pingResults: const {
        address: {
          'latency-ms': 29,
          'direct': true,
          'peer-relay': '',
          'relay': '',
          'relay-name': '',
        },
      },
    );
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        tailscaleSettingProvider.overrideWithBuild(
          (_, _) => const TailscaleProps(enabled: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: TailscaleView()),
      ),
    );
    await tester.pumpAndSettle();
    expect(core.pingedAddresses, [address]);

    await tester.tap(find.text('Control').first);
    await tester.pumpAndSettle();
    for (var index = 0; index < 7; index++) {
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
    }
    expect(core.pingedAddresses, hasLength(1));

    await tester.tap(find.text('Status').first);
    await tester.pumpAndSettle();
    expect(core.pingedAddresses, hasLength(2));
  });

  testWidgets('peer probes are limited to four concurrent requests', (
    tester,
  ) async {
    loadAppLocalizations(const Locale('en'));
    const addresses = [
      '100.64.0.11',
      '100.64.0.12',
      '100.64.0.13',
      '100.64.0.14',
      '100.64.0.15',
    ];
    final completers = {
      for (final address in addresses) address: Completer<Object?>(),
    };
    final core = _TailscaleCore(
      backendState: 'Running',
      authUrl: '',
      online: true,
      peers: [
        for (final address in addresses)
          {
            'hostname': address,
            'os': 'linux',
            'online': true,
            'active': true,
            'direct': true,
            'peer-relay': '',
            'relay': '',
            'relay-name': '',
            'addresses': [address],
          },
      ],
      pingCompleters: completers,
    );
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        tailscaleSettingProvider.overrideWithBuild(
          (_, _) => const TailscaleProps(enabled: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: TailscaleView()),
      ),
    );
    await tester.pumpAndSettle();

    expect(core.pingedAddresses, addresses.take(4).toList());

    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(core.pingedAddresses, addresses);

    for (final address in addresses) {
      final completer = completers[address]!;
      if (!completer.isCompleted) {
        completer.complete({
          'latency-ms': 29,
          'direct': true,
          'peer-relay': '',
          'relay': '',
          'relay-name': '',
        });
      }
    }
    await tester.pump();
  });

  testWidgets('status does not fall back to the global interface', (
    tester,
  ) async {
    loadAppLocalizations(const Locale('en'));
    final previousLister = listNetworkInterfaces;
    addTearDown(() => listNetworkInterfaces = previousLister);
    listNetworkInterfaces = ({bool includeLoopback = false}) async => [
      testNetworkInterface('WLAN', addresses: ['192.168.1.20']),
    ];
    final core = _TailscaleCore(interfaceName: '');
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        tailscaleSettingProvider.overrideWithBuild(
          (_, _) => const TailscaleProps(enabled: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    container
        .read(patchClashConfigProvider.notifier)
        .update(
          (state) => state.copyWith(
            interfaceNameMode: InterfaceNameMode.custom,
            interfaceName: 'Ethernet',
          ),
        );
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: TailscaleView()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No network interface selected'), findsOneWidget);
    expect(find.text('Ethernet'), findsNothing);

    await tester.tap(find.text('Control').first);
    await tester.pumpAndSettle();
    expect(find.text('No network interface selected'), findsOneWidget);

    await tester.tap(find.text('Interface name'));
    await tester.pumpAndSettle();
    expect(find.text('WLAN (192.168.1.20)'), findsOneWidget);
    expect(find.text('Follow global interface'), findsNothing);
  });

  testWidgets('unknown relay names fall back without showing codes', (
    tester,
  ) async {
    loadAppLocalizations(const Locale('en'));
    final core = _TailscaleCore(
      backendState: 'Running',
      authUrl: '',
      online: true,
      peers: const [
        {
          'hostname': 'custom-relay',
          'os': 'linux',
          'online': true,
          'active': true,
          'direct': false,
          'peer-relay': '',
          'relay': 'xyz',
          'relay-name': 'Custom City',
          'addresses': <String>[],
        },
        {
          'hostname': 'unnamed-relay',
          'os': 'linux',
          'online': true,
          'active': true,
          'direct': false,
          'peer-relay': '',
          'relay': 'abc',
          'relay-name': '',
          'addresses': <String>[],
        },
      ],
    );
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        tailscaleSettingProvider.overrideWithBuild(
          (_, _) => const TailscaleProps(enabled: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: TailscaleView()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Relay · Custom City'), findsOneWidget);
    expect(find.text('Relay'), findsOneWidget);
    expect(find.textContaining('xyz'), findsNothing);
    expect(find.textContaining('abc'), findsNothing);
  });
}
