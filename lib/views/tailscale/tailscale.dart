import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum _TailscaleSection { status, control, info }

const _tailscalePollsBetweenPings = 5;
const _tailscalePingConcurrency = 4;
const _tailscalePingTimeout = Duration(seconds: 3);

class TailscaleView extends ConsumerStatefulWidget {
  const TailscaleView({super.key});

  @override
  ConsumerState<TailscaleView> createState() => _TailscaleViewState();
}

class _TailscaleViewState extends ConsumerState<TailscaleView>
    with WidgetsBindingObserver, ActivePollingMixin<TailscaleView> {
  var _section = _TailscaleSection.status;
  TailscaleStatus? _status;
  String? _statusError;
  var _statusLoading = false;
  final Map<String, TailscalePingResult> _peerLatencies = {};
  var _pollsUntilPing = 0;
  var _pingGeneration = 0;
  int? _activePingGeneration;

  CoreController get _core => ref.read(coreHandlerProvider);

  @override
  Duration get pollInterval => const Duration(seconds: 5);

  @override
  Future<void> poll(bool Function() isCurrent) async {
    final enabled = ref.read(tailscaleSettingProvider).enabled;
    final connected = ref.read(coreStatusProvider) == CoreStatus.connected;
    if (!enabled || !connected) {
      if (!isCurrent()) {
        return;
      }
      _invalidatePeerPings();
      if (!isCurrent() ||
          (_status == null &&
              _statusError == null &&
              !_statusLoading &&
              _peerLatencies.isEmpty)) {
        return;
      }
      setState(() {
        _status = null;
        _statusError = null;
        _statusLoading = false;
        _peerLatencies.clear();
      });
      return;
    }
    if (_status == null && !_statusLoading) {
      setState(() => _statusLoading = true);
    }
    try {
      final status = await _core.getTailscaleStatus(tailscaleProxyName);
      if (!isCurrent()) {
        return;
      }
      final shouldProbe = _section == _TailscaleSection.status && status.online;
      final targets = shouldProbe
          ? _tailscalePingTargets(status)
          : const <String>[];
      final targetSet = targets.toSet();
      var probeDue = false;
      setState(() {
        _status = status;
        _statusError = null;
        _statusLoading = false;
        _peerLatencies.removeWhere((address, _) {
          return !shouldProbe || !targetSet.contains(address);
        });
        if (shouldProbe && targets.isNotEmpty && _pollsUntilPing <= 0) {
          _pollsUntilPing = _tailscalePollsBetweenPings;
          probeDue = true;
        } else if (shouldProbe && targets.isNotEmpty) {
          _pollsUntilPing--;
        } else {
          _pollsUntilPing = 0;
        }
      });
      _syncRoutes(status);
      if (!shouldProbe || targets.isEmpty) {
        _invalidatePeerPings();
      } else if (probeDue) {
        _startPeerPings(targets, isCurrent);
      }
    } catch (error) {
      if (!isCurrent()) {
        return;
      }
      _invalidatePeerPings();
      commonPrint.log(
        'tailscale status error: $error',
        logLevel: coreFailureLogLevel(error),
      );
      setState(() {
        _status = null;
        _statusError = error.toString();
        _statusLoading = false;
        _peerLatencies.clear();
      });
    }
  }

  void _selectSection(_TailscaleSection section) {
    if (_section == section) {
      return;
    }
    setState(() {
      _section = section;
      if (section != _TailscaleSection.status) {
        _peerLatencies.clear();
      }
    });
    if (section == _TailscaleSection.status) {
      _invalidatePeerPings();
      restartPolling();
    } else if (section == _TailscaleSection.control) {
      _invalidatePeerPings();
      startPolling();
    } else {
      stopPolling();
    }
  }

  @override
  void stopPolling() {
    _invalidatePeerPings();
    _peerLatencies.clear();
    super.stopPolling();
  }

  void _invalidatePeerPings() {
    _pingGeneration++;
    _activePingGeneration = null;
    _pollsUntilPing = 0;
  }

  void _startPeerPings(List<String> addresses, bool Function() isCurrent) {
    if (_activePingGeneration == _pingGeneration) {
      return;
    }
    final generation = ++_pingGeneration;
    _activePingGeneration = generation;
    unawaited(_probePeers(addresses, generation, isCurrent));
  }

  Future<void> _probePeers(
    List<String> addresses,
    int generation,
    bool Function() isCurrent,
  ) async {
    var nextIndex = 0;
    Future<void> worker() async {
      while (true) {
        if (!_isPingCurrent(generation, isCurrent)) {
          return;
        }
        if (nextIndex >= addresses.length) {
          return;
        }
        final address = addresses[nextIndex++];
        if (!_isCurrentOnlinePeer(address)) {
          continue;
        }
        try {
          final result = await _core
              .pingTailscale(tailscaleProxyName, address)
              .timeout(_tailscalePingTimeout);
          if (!_isPingCurrent(generation, isCurrent) || !mounted) {
            return;
          }
          if (!_isCurrentOnlinePeer(address)) {
            continue;
          }
          setState(() => _peerLatencies[address] = result);
        } catch (error) {
          if (!_isPingCurrent(generation, isCurrent) || !mounted) {
            return;
          }
          setState(() => _peerLatencies.remove(address));
          commonPrint.log(
            'tailscale ping $address error: $error',
            logLevel: coreFailureLogLevel(error),
          );
        }
      }
    }

    final workerCount = addresses.length < _tailscalePingConcurrency
        ? addresses.length
        : _tailscalePingConcurrency;
    await Future.wait([
      for (var index = 0; index < workerCount; index++) worker(),
    ]);
    if (generation == _pingGeneration && _activePingGeneration == generation) {
      _activePingGeneration = null;
    }
  }

  bool _isPingCurrent(int generation, bool Function() isCurrent) {
    return mounted &&
        _section == _TailscaleSection.status &&
        generation == _pingGeneration &&
        isCurrent();
  }

  bool _isCurrentOnlinePeer(String address) {
    final status = _status;
    if (status == null || !status.online) {
      return false;
    }
    for (final peer in status.peers) {
      if (peer.online && _tailscalePeerAddress(peer) == address) {
        return true;
      }
    }
    return false;
  }

  void _syncRoutes(TailscaleStatus status) {
    if (!status.online || status.routes.isEmpty) {
      return;
    }
    final current = ref.read(tailscaleSettingProvider).routes;
    final currentSet = current.toSet();
    final added = status.routes
        .where((route) => !currentSet.contains(route))
        .toList();
    if (added.isEmpty) {
      return;
    }
    final routes = [...current, ...added]..sort();
    ref
        .read(tailscaleSettingProvider.notifier)
        .update((state) => state.copyWith(routes: routes));
  }

  Future<void> _login() async {
    try {
      await _core.loginTailscale(tailscaleProxyName);
      restartPolling();
    } catch (error) {
      dialogs.showBanner(error.toString(), level: BannerLevel.error);
    }
  }

  Future<void> _logout() async {
    try {
      await _core.logoutTailscale(tailscaleProxyName);
      restartPolling();
    } catch (error) {
      dialogs.showBanner(error.toString(), level: BannerLevel.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return BaseScaffold(
      title: appLocalizations.tailscale,
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16).copyWith(
              top: context.sectionsTopPadding,
              bottom: 16 + context.bottomInset,
            ),
            sliver: SliverMainAxisGroup(
              slivers: [
                SliverToBoxAdapter(
                  child: SegmentedControl<_TailscaleSection>(
                    segments: [
                      (
                        _TailscaleSection.status,
                        appLocalizations.tailscaleStatus,
                      ),
                      (
                        _TailscaleSection.control,
                        appLocalizations.tailscaleControl,
                      ),
                      (_TailscaleSection.info, appLocalizations.tailscaleInfo),
                    ],
                    value: _section,
                    onChanged: _selectSection,
                  ),
                ),
                switch (_section) {
                  _TailscaleSection.status => _TailscaleStatusSection(
                    status: _status,
                    error: _statusError,
                    loading: _statusLoading,
                    peerLatencies: _peerLatencies,
                    onLogin: _login,
                    onLogout: _logout,
                  ),
                  _TailscaleSection.control => const SliverToBoxAdapter(
                    child: _TailscaleControlSection(),
                  ),
                  _TailscaleSection.info => const SliverToBoxAdapter(
                    child: _TailscaleInfoSection(),
                  ),
                },
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TailscaleStatusSection extends ConsumerWidget {
  final TailscaleStatus? status;
  final String? error;
  final bool loading;
  final Map<String, TailscalePingResult> peerLatencies;
  final Future<void> Function() onLogin;
  final Future<void> Function() onLogout;

  const _TailscaleStatusSection({
    required this.status,
    required this.error,
    required this.loading,
    required this.peerLatencies,
    required this.onLogin,
    required this.onLogout,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final props = ref.watch(tailscaleSettingProvider);
    final mode = ref.watch(
      patchClashConfigProvider.select((state) => state.mode),
    );
    final connected = ref.watch(coreStatusProvider) == CoreStatus.connected;
    final hostname = props.hostname.trim();
    final interfaceName = props.interfaceName.trim();
    final runtime = status;
    final shownHostname = runtime?.hostname.trim().isNotEmpty == true
        ? runtime!.hostname
        : hostname;
    final shownInterfaceName = runtime?.interfaceName.trim().isNotEmpty == true
        ? runtime!.interfaceName.trim()
        : interfaceName;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: generateSection(
            title: appLocalizations.tailscaleStatus,
            items: [
              ListItem(
                leading: const GlyphIcon(AppGlyphs.verified),
                title: Text(appLocalizations.enabled),
                trailing: Text(
                  props.enabled ? appLocalizations.yes : appLocalizations.no,
                ),
              ),
              if (props.enabled) ...[
                if (props.routeTailnet && mode != Mode.rule)
                  ListItem(
                    leading: const GlyphIcon(AppGlyphs.warning),
                    title: Text(appLocalizations.tailscaleRuleModeRequired),
                    subtitle: Text(
                      appLocalizations.tailscaleRuleModeDescription,
                    ),
                    trailing: Text(appLocalizations.rule),
                    onTap: () => ref
                        .read(setupActionProvider.notifier)
                        .changeMode(Mode.rule),
                  ),
                if (!connected)
                  ListItem(
                    leading: const GlyphIcon(AppGlyphs.info),
                    title: Text(appLocalizations.tailscaleWaitingForCore),
                  )
                else if (loading && runtime == null)
                  ListItem(
                    leading: const GlyphIcon(AppGlyphs.clock),
                    title: Text(appLocalizations.loading),
                  )
                else if (error != null)
                  ListItem(
                    leading: const GlyphIcon(AppGlyphs.error),
                    title: Text(appLocalizations.error),
                    subtitle: Text(error!),
                  )
                else if (runtime != null) ...[
                  if (runtime.backendState.isNotEmpty)
                    ListItem(
                      leading: const GlyphIcon(AppGlyphs.status),
                      title: Text(appLocalizations.tailscaleBackendState),
                      trailing: Text(
                        _tailscaleStateLabel(
                          appLocalizations,
                          runtime.backendState,
                        ),
                      ),
                    ),
                  if (runtime.addresses.isNotEmpty)
                    ListItem(
                      leading: const GlyphIcon(AppGlyphs.devices),
                      title: Text(appLocalizations.tailscaleNodeAddress),
                      subtitle: Text(runtime.addresses.join(', ')),
                    ),
                  if (runtime.routes.isNotEmpty)
                    ListItem(
                      leading: const GlyphIcon(AppGlyphs.rules),
                      title: Text(appLocalizations.tailscaleRoutes),
                      subtitle: Text(runtime.routes.join(', ')),
                    ),
                  if (runtime.health.isNotEmpty)
                    ListItem(
                      leading: const GlyphIcon(AppGlyphs.warning),
                      title: Text(appLocalizations.tailscaleHealth),
                      subtitle: Text(runtime.health.join('\n')),
                    ),
                  if (runtime.health.isEmpty)
                    ListItem(
                      leading: const GlyphIcon(AppGlyphs.verified),
                      title: Text(appLocalizations.tailscaleHealth),
                      trailing: Text(appLocalizations.tailscaleNoHealthIssues),
                    ),
                  if (runtime.authUrl.isNotEmpty)
                    ListItem(
                      leading: const GlyphIcon(AppGlyphs.link),
                      title: Text(appLocalizations.tailscaleLoginUrl),
                      subtitle: Text(runtime.authUrl),
                      trailing: const GlyphIcon(AppGlyphs.openExternal),
                      onTap: () => dialogs.openUrl(runtime.authUrl),
                    ),
                  if (runtime.needsLogin)
                    ListItem(
                      leading: const GlyphIcon(AppGlyphs.account),
                      title: Text(appLocalizations.tailscaleLogin),
                      trailing: const GlyphIcon(AppGlyphs.chevronForward),
                      onTap: () => unawaited(onLogin()),
                    ),
                  if (runtime.online)
                    ListItem(
                      leading: const GlyphIcon(AppGlyphs.lockOpen),
                      title: Text(appLocalizations.tailscaleLogout),
                      trailing: const GlyphIcon(AppGlyphs.chevronForward),
                      onTap: () => unawaited(onLogout()),
                    ),
                ],
                ListItem(
                  leading: const GlyphIcon(AppGlyphs.devices),
                  title: Text(appLocalizations.hostname),
                  trailing: Text(
                    shownHostname.isEmpty
                        ? appLocalizations.defaultText
                        : shownHostname,
                  ),
                ),
                ListItem(
                  leading: const GlyphIcon(AppGlyphs.wifi),
                  title: Text(appLocalizations.interfaceName),
                  trailing: Text(
                    shownInterfaceName.isEmpty
                        ? appLocalizations.tailscaleInterfaceNotSelected
                        : shownInterfaceName,
                  ),
                ),
                if (runtime != null && runtime.controlUrl.isNotEmpty)
                  ListItem(
                    leading: const GlyphIcon(AppGlyphs.link),
                    title: Text(appLocalizations.tailscaleControlServer),
                    subtitle: Text(runtime.controlUrl),
                  ),
                if (runtime != null && runtime.magicDnsSuffix.isNotEmpty)
                  ListItem(
                    leading: const GlyphIcon(AppGlyphs.dns),
                    title: Text(appLocalizations.tailscaleMagicDns),
                    subtitle: Text(runtime.magicDnsSuffix),
                  ),
                ListItem(
                  leading: const GlyphIcon(AppGlyphs.shuffle),
                  title: Text(appLocalizations.tailscaleRouteTailnet),
                  trailing: Text(
                    props.routeTailnet
                        ? appLocalizations.yes
                        : appLocalizations.no,
                  ),
                ),
              ],
            ],
            footer: appLocalizations.tailscaleNetworkDescription,
          ),
        ),
        if (runtime != null && runtime.peers.isNotEmpty)
          _TailscalePeerSliver(peers: runtime.peers, latencies: peerLatencies),
      ],
    );
  }
}

class _TailscalePeerSliver extends StatelessWidget {
  final List<TailscalePeer> peers;
  final Map<String, TailscalePingResult> latencies;

  const _TailscalePeerSliver({required this.peers, required this.latencies});

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final onlineCount = peers.where((peer) => peer.online).length;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ListHeader(
            title: appLocalizations.tailscaleDevices,
            caption: appLocalizations.tailscaleDevicesSummary(
              onlineCount,
              peers.length,
            ),
          ),
        ),
        SliverPrismList(
          itemCount: peers.length,
          itemBuilder: (context, index) {
            final peer = peers[index];
            final address = _tailscalePeerAddress(peer);
            return ItemPositionProvider(
              position: ItemPosition.get(index, peers.length),
              child: _TailscalePeerItem(
                peer: peer,
                latency: address.isEmpty ? null : latencies[address],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _TailscalePeerItem extends StatelessWidget {
  final TailscalePeer peer;
  final TailscalePingResult? latency;

  const _TailscalePeerItem({required this.peer, required this.latency});

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final os = _tailscaleOsLabel(peer.os);
    return ListItem(
      leading: GlyphIcon(
        AppGlyphs.devices,
        color: peer.online ? colorScheme.success : colorScheme.onSurfaceVariant,
      ),
      title: Text(
        peer.hostname.isEmpty
            ? appLocalizations.tailscaleUnknownDevice
            : peer.hostname,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: os.isEmpty ? null : Text(os),
      trailing: _buildStatus(context, appLocalizations),
    );
  }

  Widget _buildStatus(BuildContext context, AppLocalizations appLocalizations) {
    final colorScheme = context.colorScheme;
    if (!peer.online) {
      return Text(
        appLocalizations.tailscaleOffline,
        style: TextStyle(color: colorScheme.onSurfaceVariant),
      );
    }
    final ping = latency;
    if (peer.active) {
      if (peer.direct) {
        final directPing = ping?.direct == true ? ping : null;
        return _tailscaleStatusText(
          _tailscaleConnectionText(
            mode: appLocalizations.tailscaleDirect,
            latencyMs: directPing?.latencyMs,
          ),
          colorScheme.success,
        );
      }
      if (_tailscalePeerHasRelay(peer)) {
        final relayPing = ping != null && _tailscalePingHasRelay(ping)
            ? ping
            : null;
        return _tailscaleStatusText(
          _tailscaleConnectionText(
            mode: appLocalizations.tailscaleRelay,
            city: _tailscaleRelayCity(
              appLocalizations,
              relay: peer.relay,
              relayName: peer.relayName,
              peerRelay: peer.peerRelay,
            ),
            latencyMs: relayPing?.latencyMs,
          ),
          colorScheme.warning,
        );
      }
      return _tailscaleStatusText(
        appLocalizations.tailscaleOnline,
        colorScheme.onSurfaceVariant,
      );
    }
    if (ping != null) {
      if (ping.direct) {
        return _tailscaleStatusText(
          _tailscaleConnectionText(
            mode: appLocalizations.tailscaleDirect,
            latencyMs: ping.latencyMs,
          ),
          colorScheme.success,
        );
      }
      if (_tailscalePingHasRelay(ping)) {
        return _tailscaleStatusText(
          _tailscaleConnectionText(
            mode: appLocalizations.tailscaleRelay,
            city: _tailscaleRelayCity(
              appLocalizations,
              relay: ping.relay,
              relayName: ping.relayName,
              peerRelay: ping.peerRelay,
            ),
            latencyMs: ping.latencyMs,
          ),
          colorScheme.warning,
        );
      }
    }
    return _tailscaleStatusText(
      appLocalizations.tailscaleOnline,
      colorScheme.onSurfaceVariant,
    );
  }
}

String _tailscalePeerAddress(TailscalePeer peer) {
  if (peer.addresses.isEmpty) {
    return '';
  }
  return peer.addresses.first.trim();
}

List<String> _tailscalePingTargets(TailscaleStatus status) {
  final addresses = <String>[];
  final seen = <String>{};
  for (final peer in status.peers) {
    if (!peer.online) {
      continue;
    }
    final address = _tailscalePeerAddress(peer);
    if (address.isEmpty || !seen.add(address)) {
      continue;
    }
    addresses.add(address);
  }
  return addresses;
}

bool _tailscalePeerHasRelay(TailscalePeer peer) {
  return peer.peerRelay.trim().isNotEmpty ||
      peer.relay.trim().isNotEmpty ||
      peer.relayName.trim().isNotEmpty;
}

bool _tailscalePingHasRelay(TailscalePingResult ping) {
  return !ping.direct &&
      (ping.peerRelay.trim().isNotEmpty ||
          ping.relay.trim().isNotEmpty ||
          ping.relayName.trim().isNotEmpty);
}

String _tailscaleConnectionText({
  required String mode,
  String city = '',
  int? latencyMs,
}) {
  final parts = <String>[mode];
  final trimmedCity = city.trim();
  if (trimmedCity.isNotEmpty) {
    parts.add(trimmedCity);
  }
  if (latencyMs != null) {
    parts.add('$latencyMs ms');
  }
  return parts.join(' · ');
}

Widget _tailscaleStatusText(String text, Color color) {
  return Text(text, style: TextStyle(color: color));
}

String _tailscaleRelayCity(
  AppLocalizations appLocalizations, {
  String relay = '',
  String relayName = '',
  String peerRelay = '',
}) {
  if (peerRelay.trim().isNotEmpty) {
    return '';
  }
  final code = relay.trim().toLowerCase();
  final localized = switch (code) {
    'nyc' => appLocalizations.tailscaleDerpNyc,
    'sfo' => appLocalizations.tailscaleDerpSfo,
    'sin' => appLocalizations.tailscaleDerpSin,
    'fra' => appLocalizations.tailscaleDerpFra,
    'syd' => appLocalizations.tailscaleDerpSyd,
    'bom' => appLocalizations.tailscaleDerpBom,
    'tok' => appLocalizations.tailscaleDerpTok,
    'lhr' => appLocalizations.tailscaleDerpLhr,
    'dfw' => appLocalizations.tailscaleDerpDfw,
    'sea' => appLocalizations.tailscaleDerpSea,
    'sao' => appLocalizations.tailscaleDerpSao,
    'ord' => appLocalizations.tailscaleDerpOrd,
    'den' => appLocalizations.tailscaleDerpDen,
    'ams' => appLocalizations.tailscaleDerpAms,
    'jnb' => appLocalizations.tailscaleDerpJnb,
    'mia' => appLocalizations.tailscaleDerpMia,
    'lax' => appLocalizations.tailscaleDerpLax,
    'par' => appLocalizations.tailscaleDerpPar,
    'mad' => appLocalizations.tailscaleDerpMad,
    'hkg' => appLocalizations.tailscaleDerpHkg,
    'tor' => appLocalizations.tailscaleDerpTor,
    'waw' => appLocalizations.tailscaleDerpWaw,
    'dbi' => appLocalizations.tailscaleDerpDbi,
    'nai' => appLocalizations.tailscaleDerpNai,
    'nue' => appLocalizations.tailscaleDerpNue,
    'iad' => appLocalizations.tailscaleDerpIad,
    'hel' => appLocalizations.tailscaleDerpHel,
    _ => '',
  };
  if (localized.isNotEmpty) {
    return localized;
  }
  final name = relayName.trim();
  if (name.isEmpty || name.toLowerCase() == code) {
    return '';
  }
  return name;
}

String _tailscaleOsLabel(String os) {
  final value = os.trim();
  if (value.isEmpty || value != value.toLowerCase()) {
    return value;
  }
  return value[0].toUpperCase() + value.substring(1);
}

class _TailscaleControlSection extends StatelessWidget {
  const _TailscaleControlSection();

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return Column(
      children: [
        generateSection(
          title: appLocalizations.general,
          items: [
            ConfigToggleItem(
              selector: tailscaleSettingProvider.select(
                (state) => state.enabled,
              ),
              title: (localizations) => localizations.enabled,
              leading: const GlyphIcon(AppGlyphs.verified),
              onChanged: (ref, value) =>
                  _update(ref, (state) => state.copyWith(enabled: value)),
            ),
            ConfigTextItem(
              selector: tailscaleSettingProvider.select(
                (state) => state.hostname,
              ),
              title: (localizations) => localizations.hostname,
              leading: const GlyphIcon(AppGlyphs.devices),
              allowEmpty: true,
              maxLength: TextInputLimits.domain,
              onChanged: (ref, value) => _update(
                ref,
                (state) => state.copyWith(hostname: value.trim()),
              ),
            ),
            const _TailscaleAuthKeyItem(),
          ],
        ),
        generateSection(
          title: appLocalizations.network,
          items: [
            const _TailscaleInterfaceItem(),
            ConfigToggleItem(
              selector: tailscaleSettingProvider.select(
                (state) => state.routeTailnet,
              ),
              title: (localizations) => localizations.tailscaleRouteTailnet,
              leading: const GlyphIcon(AppGlyphs.shuffle),
              onChanged: (ref, value) =>
                  _update(ref, (state) => state.copyWith(routeTailnet: value)),
            ),
            ConfigToggleItem(
              selector: tailscaleSettingProvider.select((state) => state.udp),
              title: (localizations) => localizations.tailscaleUdp,
              leading: const GlyphIcon(AppGlyphs.connections),
              onChanged: (ref, value) =>
                  _update(ref, (state) => state.copyWith(udp: value)),
            ),
            ConfigToggleItem(
              selector: tailscaleSettingProvider.select(
                (state) => state.acceptRoutes,
              ),
              title: (localizations) => localizations.tailscaleAcceptRoutes,
              leading: const GlyphIcon(AppGlyphs.rules),
              onChanged: (ref, value) =>
                  _update(ref, (state) => state.copyWith(acceptRoutes: value)),
            ),
            ConfigTextItem(
              selector: tailscaleSettingProvider.select(
                (state) => state.routes.join(', '),
              ),
              title: (localizations) => localizations.tailscaleRoutes,
              leading: const GlyphIcon(AppGlyphs.rules),
              allowEmpty: true,
              maxLength: TextInputLimits.rule,
              normalize: _normalizeRoutes,
              validator: _validateRoutes,
              onChanged: (ref, value) => _update(
                ref,
                (state) => state.copyWith(routes: _parseRoutes(value)),
              ),
            ),
            ConfigTextItem(
              selector: tailscaleSettingProvider.select(
                (state) => state.exitNode,
              ),
              title: (localizations) => localizations.tailscaleExitNode,
              leading: const GlyphIcon(AppGlyphs.openExternal),
              allowEmpty: true,
              maxLength: TextInputLimits.cidr,
              onChanged: (ref, value) => _update(
                ref,
                (state) => state.copyWith(exitNode: value.trim()),
              ),
            ),
            ConfigToggleItem(
              selector: tailscaleSettingProvider.select(
                (state) => state.exitNodeAllowLanAccess,
              ),
              title: (localizations) => localizations.tailscaleExitNodeAllowLan,
              leading: const GlyphIcon(AppGlyphs.devices),
              onChanged: (ref, value) => _update(
                ref,
                (state) => state.copyWith(exitNodeAllowLanAccess: value),
              ),
            ),
          ],
          footer: appLocalizations.tailscaleNetworkDescription,
        ),
        generateSection(
          title: appLocalizations.account,
          items: [
            ConfigTextItem(
              selector: tailscaleSettingProvider.select(
                (state) => state.controlUrl,
              ),
              title: (localizations) => localizations.tailscaleControlServer,
              leading: const GlyphIcon(AppGlyphs.link),
              allowEmpty: true,
              keyboardType: TextInputType.url,
              maxLength: TextInputLimits.uri,
              onChanged: (ref, value) => _update(
                ref,
                (state) => state.copyWith(controlUrl: value.trim()),
              ),
            ),
            ConfigTextItem(
              selector: tailscaleSettingProvider.select(
                (state) => state.stateDir,
              ),
              title: (localizations) => localizations.tailscaleStateDirectory,
              leading: const GlyphIcon(AppGlyphs.profiles),
              maxLength: TextInputLimits.url,
              onChanged: (ref, value) => _update(
                ref,
                (state) => state.copyWith(stateDir: value.trim()),
              ),
            ),
            ConfigToggleItem(
              selector: tailscaleSettingProvider.select(
                (state) => state.ephemeral,
              ),
              title: (localizations) => localizations.tailscaleEphemeral,
              leading: const GlyphIcon(AppGlyphs.clock),
              onChanged: (ref, value) =>
                  _update(ref, (state) => state.copyWith(ephemeral: value)),
            ),
          ],
        ),
        generateSection(
          title: appLocalizations.outbound,
          items: [
            ConfigTextItem(
              selector: tailscaleSettingProvider.select(
                (state) => state.dialerProxy,
              ),
              title: (localizations) => localizations.dialerProxy,
              leading: const GlyphIcon(AppGlyphs.proxies),
              allowEmpty: true,
              maxLength: TextInputLimits.name,
              onChanged: (ref, value) => _update(
                ref,
                (state) => state.copyWith(dialerProxy: value.trim()),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

String _normalizeRoutes(String value) => _parseRoutes(value).join(', ');

String? _validateRoutes(String? value, AppLocalizations appLocalizations) {
  for (final route in _parseRoutes(value ?? '')) {
    if (!isCidr(route)) {
      return appLocalizations.invalidCidrContent;
    }
  }
  return null;
}

List<String> _parseRoutes(String value) {
  return value
      .split(RegExp(r'[,\s]+'))
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toSet()
      .toList();
}

class _TailscaleInfoSection extends StatelessWidget {
  const _TailscaleInfoSection();

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return generateSection(
      title: appLocalizations.tailscaleInfo,
      items: [
        ListItem(
          leading: const GlyphIcon(AppGlyphs.tailscale),
          title: Text(appLocalizations.tailscale),
          subtitle: Text(appLocalizations.tailscaleUserspaceDescription),
        ),
        ListItem(
          leading: const GlyphIcon(AppGlyphs.wifi),
          title: Text(appLocalizations.network),
          subtitle: Text(appLocalizations.tailscaleNetworkDescription),
        ),
        ListItem(
          leading: const GlyphIcon(AppGlyphs.rules),
          title: Text(appLocalizations.outbound),
          subtitle: Text(appLocalizations.tailscaleRoutingDescription),
        ),
        ListItem(
          leading: const GlyphIcon(AppGlyphs.warning),
          title: Text(appLocalizations.disclaimer),
          subtitle: Text(appLocalizations.tailscaleLimitationsDescription),
        ),
      ],
    );
  }
}

class _TailscaleAuthKeyItem extends ConsumerWidget {
  const _TailscaleAuthKeyItem();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final value = ref.watch(
      tailscaleSettingProvider.select((state) => state.authKey),
    );
    return ListItem(
      leading: const GlyphIcon(AppGlyphs.key),
      title: Text(appLocalizations.tailscaleAuthKey),
      subtitle: Text(value.isEmpty ? appLocalizations.none : '********'),
      trailing: const GlyphIcon(AppGlyphs.edit),
      onTap: () => _edit(context, ref, value),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, String value) async {
    final appLocalizations = context.appLocalizations;
    final result = await dialogs.showCommonDialog<String>(
      child: InputDialog(
        title: appLocalizations.tailscaleAuthKey,
        value: value,
        obscureText: true,
        inputFormatters: [
          FilteringTextInputFormatter.singleLineFormatter,
          ...TextInputLimits.limit(TextInputLimits.password),
        ],
      ),
    );
    if (result == null) {
      return;
    }
    _update(ref, (state) => state.copyWith(authKey: result.trim()));
  }
}

class _TailscaleInterfaceItem extends ConsumerWidget {
  const _TailscaleInterfaceItem();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final interfaceName = ref.watch(
      tailscaleSettingProvider.select((state) => state.interfaceName),
    );
    return ListItem(
      leading: const GlyphIcon(AppGlyphs.wifi),
      title: Text(appLocalizations.interfaceName),
      subtitle: Text(
        interfaceName.trim().isEmpty
            ? appLocalizations.tailscaleInterfaceNotSelected
            : interfaceName.trim(),
      ),
      trailing: const GlyphIcon(AppGlyphs.chevronForward),
      onTap: () => _select(context, ref, interfaceName),
    );
  }

  Future<void> _select(
    BuildContext context,
    WidgetRef ref,
    String selected,
  ) async {
    final appLocalizations = context.appLocalizations;
    final interfaces = await getNetworkInterfaces();
    if (!context.mounted) {
      return;
    }
    final byName = {
      for (final interface in interfaces) interface.name: interface,
    };
    String labelOf(String name) {
      if (name.isEmpty) {
        return appLocalizations.tailscaleInterfaceNotSelected;
      }
      final interface = byName[name];
      return interface == null ? name : networkInterfaceLabel(interface);
    }

    final result = await showSheet<String>(
      context: context,
      builder: (_) => SelectionSheet<String>(
        title: appLocalizations.interfaceName,
        sections: [
          SelectionSection(items: [...byName.keys]),
        ],
        labelBuilder: labelOf,
        selectedOf: (_) => selected,
        onSelected: (item) => Navigator.of(context).pop(item),
      ),
    );
    if (result == null) {
      return;
    }
    _update(ref, (state) => state.copyWith(interfaceName: result));
  }
}

void _update(
  WidgetRef ref,
  TailscaleProps Function(TailscaleProps state) update,
) {
  ref.read(tailscaleSettingProvider.notifier).update(update);
}

String _tailscaleStateLabel(AppLocalizations localizations, String state) {
  return switch (state) {
    'Running' => localizations.connected,
    'NeedsLogin' || 'NeedsMachineAuth' => localizations.tailscaleLoginRequired,
    'Starting' => localizations.loading,
    'Stopped' || 'NoState' => localizations.disconnected,
    _ => state,
  };
}
