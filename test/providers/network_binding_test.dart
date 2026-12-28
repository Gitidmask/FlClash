import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/network_binding.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/network_interfaces.dart';

void main() {
  tearDown(() {
    listNetworkInterfaces = ({bool includeLoopback = false}) =>
        NetworkInterface.list(includeLoopback: includeLoopback);
  });

  void listing(List<NetworkInterface> interfaces) {
    listNetworkInterfaces = ({bool includeLoopback = false}) async =>
        interfaces;
  }

  group('requiredNetworkInterfaceNames', () {
    test('uses a trimmed custom global interface', () {
      expect(
        requiredNetworkInterfaceNames(
          config: const PatchClashConfig(
            interfaceNameMode: InterfaceNameMode.custom,
            interfaceName: ' Ethernet ',
          ),
        ),
        ['Ethernet'],
      );
    });

    test('ignores follow and clear modes', () {
      expect(
        requiredNetworkInterfaceNames(
          config: const PatchClashConfig(
            interfaceNameMode: InterfaceNameMode.follow,
            interfaceName: 'Ethernet',
          ),
        ),
        isEmpty,
      );
      expect(
        requiredNetworkInterfaceNames(
          config: const PatchClashConfig(
            interfaceNameMode: InterfaceNameMode.clear,
            interfaceName: 'Ethernet',
          ),
        ),
        isEmpty,
      );
    });

    test('ignores an empty custom interface', () {
      expect(
        requiredNetworkInterfaceNames(
          config: const PatchClashConfig(
            interfaceNameMode: InterfaceNameMode.custom,
            interfaceName: '  ',
          ),
        ),
        isEmpty,
      );
    });
  });

  group('checkNetworkBinding', () {
    test('rejects a custom mode without an interface', () async {
      var listed = false;
      listNetworkInterfaces = ({bool includeLoopback = false}) async {
        listed = true;
        return [];
      };

      final check = await checkNetworkBinding(
        config: const PatchClashConfig(
          interfaceNameMode: InterfaceNameMode.custom,
        ),
      );

      expect(check.selectionMissing, isTrue);
      expect(check.unavailableNames, isEmpty);
      expect(check.isHealthy, isFalse);
      expect(listed, isFalse);
    });

    test(
      'does not enumerate interfaces without an explicit selection',
      () async {
        var listed = false;
        listNetworkInterfaces = ({bool includeLoopback = false}) async {
          listed = true;
          return [];
        };

        final check = await checkNetworkBinding(
          config: const PatchClashConfig(
            interfaceNameMode: InterfaceNameMode.follow,
            interfaceName: 'Ethernet',
          ),
        );

        expect(check.isHealthy, isTrue);
        expect(listed, isFalse);
      },
    );

    test('accepts a selected interface with a usable address', () async {
      listing([
        testNetworkInterface('Ethernet', addresses: ['10.0.0.20']),
      ]);

      final check = await checkNetworkBinding(
        config: const PatchClashConfig(
          interfaceNameMode: InterfaceNameMode.custom,
          interfaceName: 'Ethernet',
        ),
      );

      expect(check.isHealthy, isTrue);
    });

    test('reports a selected interface that is absent', () async {
      listing([
        testNetworkInterface('Ethernet', addresses: ['10.0.0.20']),
      ]);

      final check = await checkNetworkBinding(
        config: const PatchClashConfig(
          interfaceNameMode: InterfaceNameMode.custom,
          interfaceName: 'WLAN',
        ),
      );

      expect(check.selectionMissing, isFalse);
      expect(check.unavailableNames, ['WLAN']);
      expect(check.isHealthy, isFalse);
    });

    test(
      'treats an interface without a usable address as unavailable',
      () async {
        listing([
          testNetworkInterface('WLAN', addresses: ['fe80::1']),
        ]);

        final check = await checkNetworkBinding(
          config: const PatchClashConfig(
            interfaceNameMode: InterfaceNameMode.custom,
            interfaceName: 'WLAN',
          ),
        );

        expect(check.unavailableNames, ['WLAN']);
        expect(check.isHealthy, isFalse);
      },
    );
  });

  test('failure notifier shows and clears an issue', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(networkBindingFailureProvider), isNull);

    container
        .read(networkBindingFailureProvider.notifier)
        .show(const NetworkBindingIssue.notSelected());
    expect(
      container.read(networkBindingFailureProvider)?.selectionMissing,
      isTrue,
    );

    container.read(networkBindingFailureProvider.notifier).clear();
    expect(container.read(networkBindingFailureProvider), isNull);
  });
}
