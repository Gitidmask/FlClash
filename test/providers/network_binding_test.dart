import 'package:fl_clash/common/network.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/network_binding.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/network_interfaces.dart';

void main() {
  tearDown(() {
    listNetworkInterfaces = ({bool includeLoopback = false}) async => [];
  });

  group('requiredNetworkInterfaceNames', () {
    test('uses only a custom global interface', () {
      expect(
        requiredNetworkInterfaceNames(
          config: const PatchClashConfig(
            interfaceNameMode: InterfaceNameMode.custom,
            interfaceName: ' Ethernet ',
          ),
          tailscale: const TailscaleProps(),
        ),
        ['Ethernet'],
      );
    });

    test('does not enforce a profile-provided interface in follow mode', () {
      expect(
        requiredNetworkInterfaceNames(
          config: const PatchClashConfig(
            interfaceNameMode: InterfaceNameMode.follow,
            interfaceName: 'Ethernet',
          ),
          tailscale: const TailscaleProps(),
        ),
        isEmpty,
      );
    });

    test('uses the Tailscale interface independently', () {
      expect(
        requiredNetworkInterfaceNames(
          config: const PatchClashConfig(),
          tailscale: const TailscaleProps(
            enabled: true,
            interfaceName: ' WLAN ',
          ),
        ),
        ['WLAN'],
      );
    });

    test('lets Tailscale inherit the custom global interface', () {
      expect(
        requiredNetworkInterfaceNames(
          config: const PatchClashConfig(
            interfaceNameMode: InterfaceNameMode.custom,
            interfaceName: 'Ethernet',
          ),
          tailscale: const TailscaleProps(enabled: true),
        ),
        ['Ethernet'],
      );
    });

    test(
      'keeps separate global and Tailscale interfaces without duplicates',
      () {
        expect(
          requiredNetworkInterfaceNames(
            config: const PatchClashConfig(
              interfaceNameMode: InterfaceNameMode.custom,
              interfaceName: 'Ethernet',
            ),
            tailscale: const TailscaleProps(
              enabled: true,
              interfaceName: 'WLAN',
            ),
          ),
          ['Ethernet', 'WLAN'],
        );
        expect(
          requiredNetworkInterfaceNames(
            config: const PatchClashConfig(
              interfaceNameMode: InterfaceNameMode.custom,
              interfaceName: 'Ethernet',
            ),
            tailscale: const TailscaleProps(
              enabled: true,
              interfaceName: 'Ethernet',
            ),
          ),
          ['Ethernet'],
        );
      },
    );

    test('ignores disabled Tailscale selection', () {
      expect(
        requiredNetworkInterfaceNames(
          config: const PatchClashConfig(),
          tailscale: const TailscaleProps(interfaceName: 'WLAN'),
        ),
        isEmpty,
      );
    });
  });

  group('checkNetworkBinding', () {
    test('rejects a custom mode without an interface', () async {
      final check = await checkNetworkBinding(
        config: const PatchClashConfig(
          interfaceNameMode: InterfaceNameMode.custom,
        ),
        tailscale: const TailscaleProps(),
      );

      expect(check.selectionMissing, isTrue);
      expect(check.unavailableNames, isEmpty);
      expect(check.isHealthy, isFalse);
    });

    test(
      'requires an explicit Tailscale interface beside a global selection',
      () async {
        var listed = false;
        listNetworkInterfaces = ({bool includeLoopback = false}) async {
          listed = true;
          return [
            testNetworkInterface('Ethernet', addresses: ['10.0.0.20']),
          ];
        };

        final check = await checkNetworkBinding(
          config: const PatchClashConfig(
            interfaceNameMode: InterfaceNameMode.custom,
            interfaceName: 'Ethernet',
          ),
          tailscale: const TailscaleProps(enabled: true),
        );

        expect(check.tailscaleSelectionMissing, isTrue);
        expect(check.selectionMissing, isFalse);
        expect(check.unavailableNames, isEmpty);
        expect(check.isHealthy, isFalse);
        expect(listed, isFalse);
      },
    );

    test(
      'rejects a Tailscale dialer proxy with a selected interface',
      () async {
        var listed = false;
        listNetworkInterfaces = ({bool includeLoopback = false}) async {
          listed = true;
          return [
            testNetworkInterface('WLAN', addresses: ['192.168.43.20']),
          ];
        };

        final check = await checkNetworkBinding(
          config: const PatchClashConfig(),
          tailscale: const TailscaleProps(
            enabled: true,
            interfaceName: 'WLAN',
            dialerProxy: 'Proxy',
          ),
        );

        expect(check.tailscaleDialerProxyConflict, isTrue);
        expect(check.selectionMissing, isFalse);
        expect(check.unavailableNames, isEmpty);
        expect(check.isHealthy, isFalse);
        expect(listed, isFalse);
      },
    );

    test(
      'does not enumerate interfaces without an explicit selection',
      () async {
        var listed = false;
        listNetworkInterfaces = ({bool includeLoopback = false}) async {
          listed = true;
          return [];
        };

        final check = await checkNetworkBinding(
          config: const PatchClashConfig(),
          tailscale: const TailscaleProps(),
        );

        expect(check.isHealthy, isTrue);
        expect(listed, isFalse);
      },
    );

    test('reports each selected interface that is absent', () async {
      listNetworkInterfaces = ({bool includeLoopback = false}) async => [
        testNetworkInterface('Ethernet', addresses: ['10.0.0.20']),
      ];

      final check = await checkNetworkBinding(
        config: const PatchClashConfig(
          interfaceNameMode: InterfaceNameMode.custom,
          interfaceName: 'Ethernet',
        ),
        tailscale: const TailscaleProps(enabled: true, interfaceName: 'WLAN'),
      );

      expect(check.selectionMissing, isFalse);
      expect(check.unavailableNames, ['WLAN']);
      expect(check.isHealthy, isFalse);
    });

    test(
      'treats an interface without a usable address as unavailable',
      () async {
        listNetworkInterfaces = ({bool includeLoopback = false}) async => [
          testNetworkInterface('WLAN', addresses: ['169.254.10.20']),
        ];

        final check = await checkNetworkBinding(
          config: const PatchClashConfig(),
          tailscale: const TailscaleProps(enabled: true, interfaceName: 'WLAN'),
        );

        expect(check.unavailableNames, ['WLAN']);
      },
    );

    test(
      'accepts all selected interfaces when each has a usable address',
      () async {
        listNetworkInterfaces = ({bool includeLoopback = false}) async => [
          testNetworkInterface('Ethernet', addresses: ['10.0.0.20']),
          testNetworkInterface('WLAN', addresses: ['192.168.43.20']),
        ];

        final check = await checkNetworkBinding(
          config: const PatchClashConfig(
            interfaceNameMode: InterfaceNameMode.custom,
            interfaceName: 'Ethernet',
          ),
          tailscale: const TailscaleProps(enabled: true, interfaceName: 'WLAN'),
        );

        expect(check.isHealthy, isTrue);
      },
    );
  });

  group('networkBindingFailureProvider', () {
    test('holds and clears the active failure', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(networkBindingFailureProvider), isNull);

      container
          .read(networkBindingFailureProvider.notifier)
          .show(const NetworkBindingIssue.unavailable(['WLAN']));

      expect(container.read(networkBindingFailureProvider)?.unavailableNames, [
        'WLAN',
      ]);

      container.read(networkBindingFailureProvider.notifier).clear();
      expect(container.read(networkBindingFailureProvider), isNull);
    });
  });
}
