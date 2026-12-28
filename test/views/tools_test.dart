import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/config/dns.dart';
import 'package:fl_clash/views/config/general.dart';
import 'package:fl_clash/views/config/mitm.dart';
import 'package:fl_clash/views/config/network.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:fl_clash/views/theme.dart';
import 'package:fl_clash/views/views.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/mitm_fakes.dart';
import '../helpers/network_interfaces.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

void main() {
  testWidgets(
    'ToolsView does not invoke navigation item builders until an item is opened',
    (tester) async {
      var builds = 0;
      final item = NavigationItem(
        glyph: AppGlyphs.logs,
        label: PageLabel.logs,
        modes: const [NavigationItemMode.more],
        builder: (_) {
          builds++;
          return const Text('lazy-tool-target');
        },
      );
      final container = ProviderContainer(
        overrides: [
          noMitmCertificate,
          moreToolsSelectorStateProvider.overrideWithValue(
            MoreToolsSelectorState(navigationItems: [item]),
          ),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;
      tester.view.physicalSize = const Size(420, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      container.read(viewSizeProvider.notifier).value = const Size(420, 840);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(child: ToolsView()),
        ),
      );
      await tester.pump();

      expect(builds, 0);

      await tester.tap(find.text('Logs'));
      await tester.pumpAndSettle();

      expect(builds, 1);
      expect(find.text('lazy-tool-target'), findsOneWidget);
    },
  );

  final toolDestinations = <String, Type>{
    'Theme': ThemeView,
    'Backup and restore': BackupAndRestore,
    'General': GeneralView,
    'DNS': DnsView,
    'Options': MitmOptionsView,
  };

  for (final entry in toolDestinations.entries) {
    testWidgets('tools opens ${entry.key}', (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final container = ProviderContainer(
        overrides: [
          noMitmCertificate,
          profilesProvider.overrideWith(TestProfiles.new),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;
      container
          .read(viewSizeProvider.notifier)
          .update((_) => const Size(1400, 1000));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(child: ToolsView()),
        ),
      );
      await tester.pump();

      final target = find.text(entry.key);
      for (var i = 0; i < 10 && target.evaluate().isEmpty; i++) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
        await tester.pump();
      }
      expect(target, findsOneWidget);
      await tester.ensureVisible(target);
      await tester.pump();
      await tester.tap(target);
      await tester.pumpAndSettle();

      expect(find.byType(entry.value), findsOneWidget);
      expect(tester.takeException(), null);
    });
  }

  testWidgets('tools opens the logs without rebuilding for each log', (
    tester,
  ) async {
    const window = Size(390, 844);
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer(
      overrides: [
        noMitmCertificate,
        profilesProvider.overrideWith(TestProfiles.new),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    navigationPort = navigation;
    addTearDown(() => navigationPort = null);
    container.read(viewSizeProvider.notifier).update((_) => window);
    container
        .read(appSettingProvider.notifier)
        .update((state) => state.copyWith(openLogs: true));
    final logs = container.read(logsProvider.notifier);
    for (var i = 0; i < 3; i++) {
      logs.add(Log(payload: 'log $i', dateTime: '2024-01-01 12:00:0$i'));
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: ToolsView()),
      ),
    );
    await tester.pump();

    var rebuilt = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.findAncestorWidgetOfExactType<ToolsView>() != null) {
        rebuilt++;
      }
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    logs.add(const Log(payload: 'log 3', dateTime: '2024-01-01 12:00:03'));
    await tester.pump();
    debugOnRebuildDirtyWidget = null;
    expect(rebuilt, 0);

    await tester.tap(find.text('Logs'));
    await tester.pumpAndSettle();

    expect(find.byType(LogsView), findsOneWidget);
    expect(tester.takeException(), null);
  });

  group('outbound interface', () {
    Future<ProviderContainer> pumpTools(
      WidgetTester tester, {
      required InterfaceNameMode mode,
      required String name,
    }) async {
      tester.view.physicalSize = const Size(1400, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final container = ProviderContainer(
        overrides: [
          noMitmCertificate,
          profilesProvider.overrideWith(TestProfiles.new),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;
      container
          .read(viewSizeProvider.notifier)
          .update((_) => const Size(1400, 2000));
      container
          .read(patchClashConfigProvider.notifier)
          .update(
            (state) =>
                state.copyWith(interfaceNameMode: mode, interfaceName: name),
          );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(child: ToolsView()),
        ),
      );
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('shows the outbound interface between settings and other', (
      tester,
    ) async {
      final previousLister = listNetworkInterfaces;
      addTearDown(() => listNetworkInterfaces = previousLister);
      listNetworkInterfaces = ({bool includeLoopback = false}) async => [
        testNetworkInterface('WLAN', addresses: ['192.168.1.20']),
      ];

      await pumpTools(tester, mode: InterfaceNameMode.custom, name: 'WLAN');
      final localizations = currentAppLocalizations;

      expect(find.text(localizations.interfaceNameMode), findsOneWidget);
      expect(
        find.text('${localizations.interfaceNameModeCustom} · WLAN'),
        findsOneWidget,
      );

      final settingsY = tester.getTopLeft(find.text(localizations.settings)).dy;
      final interfaceY = tester
          .getTopLeft(find.text(localizations.interfaceNameMode))
          .dy;
      final otherY = tester.getTopLeft(find.text(localizations.other)).dy;
      expect(settingsY, lessThan(interfaceY));
      expect(interfaceY, lessThan(otherY));
    }, skip: !Platform.isWindows);

    testWidgets('describes every outbound interface mode', (tester) async {
      final container = await pumpTools(
        tester,
        mode: InterfaceNameMode.clear,
        name: 'WLAN',
      );
      final localizations = currentAppLocalizations;
      expect(find.text(localizations.interfaceNameModeClear), findsOneWidget);

      final notifier = container.read(patchClashConfigProvider.notifier);
      notifier.update(
        (state) => state.copyWith(interfaceNameMode: InterfaceNameMode.follow),
      );
      await tester.pump();
      expect(find.text(localizations.interfaceNameModeFollow), findsOneWidget);

      notifier.update(
        (state) => state.copyWith(
          interfaceNameMode: InterfaceNameMode.custom,
          interfaceName: '',
        ),
      );
      await tester.pump();
      expect(
        find.text(localizations.networkInterfaceNotSelected),
        findsOneWidget,
      );
    }, skip: !Platform.isWindows);

    testWidgets('opens the dedicated outbound interface page', (tester) async {
      final previousLister = listNetworkInterfaces;
      addTearDown(() => listNetworkInterfaces = previousLister);
      listNetworkInterfaces = ({bool includeLoopback = false}) async => [
        testNetworkInterface('WLAN', addresses: ['192.168.1.20']),
      ];

      await pumpTools(tester, mode: InterfaceNameMode.custom, name: 'WLAN');
      await tester.tap(find.text(currentAppLocalizations.interfaceNameMode));
      await tester.pumpAndSettle();

      expect(find.byType(OutboundInterfaceView), findsOneWidget);
      expect(find.byType(InterfaceNameModeItem), findsOneWidget);
      expect(find.byType(InterfaceNameItem), findsOneWidget);
    }, skip: !Platform.isWindows);
  });
}
