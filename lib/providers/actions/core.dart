part of '../action.dart';

@Riverpod(keepAlive: true)
class CoreAction extends _$CoreAction {
  CoreController get _core => ref.read(coreHandlerProvider);

  bool get _needsBindingGuard =>
      system.isWindows &&
      ref.read(patchClashConfigProvider).interfaceNameMode ==
          InterfaceNameMode.custom;

  ({String? uplink})? _lastNetwork;
  bool _bindingOperationInProgress = false;
  bool _bindingRecoveryRequested = false;
  bool _bindingFailureApplied = false;

  @override
  void build() {}

  Future<void> initCore() async {
    final isInit =
        (await _core.api.engineStatus()).state != EngineState.created;
    await _loadCapabilities();

    final version = ref.read(versionProvider);
    if (!isInit) {
      await _core.init(version);
    } else {
      await ref.read(providersProvider.notifier).syncProviders();
    }
  }

  Future<void> _loadCapabilities() async {
    try {
      final capabilities = await _core.api.getCapabilities();
      ref.read(coreCapabilitiesStateProvider.notifier).value = capabilities;
    } catch (error) {
      commonPrint.log(
        'core capabilities unavailable: ${compactError(error)}',
        logLevel: coreFailureLogLevel(error),
      );
    }
  }

  Future<void> startCore() async {
    ref.read(coreStatusProvider.notifier).value = CoreStatus.connecting;
    try {
      if (_needsBindingGuard) {
        final bindingCheck = await _checkNetworkBinding();
        if (!bindingCheck.isHealthy) {
          ref.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
          await _stopForBindingFailure(bindingCheck);
          return;
        }
      }
      final result = await startLifecycle();
      await _applyLifecycleResult(result);
    } catch (error) {
      _markStopped(error);
      dialogs.showBanner(
        ref.read(coreStopReasonProvider) ?? '',
        level: BannerLevel.error,
      );
    }
  }

  void _markStopped(Object error) {
    ref.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    commonPrint.log('Core start failed: $error', logLevel: LogLevel.warning);
    final reason = coreStopReason(error, currentAppLocalizations);
    ref.read(coreStopReasonProvider.notifier).value = reason.isEmpty
        ? null
        : reason;
  }

  @protected
  Future<CoreLifecycleResult> startLifecycle() {
    return _core.start();
  }

  @protected
  Future<CoreLifecycleResult> restartLifecycle() {
    return _core.restart();
  }

  // statusFirst lets _onCrash catch a crash during initCore itself.
  Future<bool> _applyLifecycleResult(
    CoreLifecycleResult result, {
    bool statusFirst = false,
  }) async {
    if (result.outcome == CoreLifecycleOutcome.superseded) {
      return false;
    }
    ref
        .read(setupActionProvider.notifier)
        ._refuseUnprivilegedTun(result.session);
    if (statusFirst) {
      ref.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      await initCore();
    } else {
      await initCore();
      ref.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    }
    if (ref.read(patchClashConfigProvider).mitm.enable) {
      unawaited(ref.read(mitmTrustStateProvider.notifier).refresh());
    }
    return true;
  }

  /// Only another default uplink strands the open connections. Any other
  /// change, losing the uplink included, leaves them to the Core's soft path.
  Future<void> reportNetworkChange(String? uplink) async {
    if (system.isWindows && !await enforceNetworkBinding()) {
      return;
    }
    final last = _lastNetwork;
    _lastNetwork = (uplink: uplink);
    if (ref.read(coreStatusProvider) != CoreStatus.connected) {
      return;
    }
    try {
      await _core.api.updateNetwork(
        interfaceChanged:
            last != null && uplink != null && uplink != last.uplink,
      );
    } catch (error) {
      commonPrint.log(
        'reportNetworkChange error: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
  }

  Future<bool> checkNetworkBindingGuard({bool shouldRun = false}) async {
    if (!system.isWindows) {
      return true;
    }
    final check = await _checkNetworkBinding();
    if (check.isHealthy) {
      return true;
    }
    if (shouldRun) {
      _bindingRecoveryRequested = true;
    }
    await _stopForBindingFailure(check);
    return false;
  }

  Future<bool> enforceNetworkBinding() async {
    if (!system.isWindows) {
      return true;
    }
    final status = ref.read(coreStatusProvider);
    final hasIssue = ref.read(networkBindingFailureProvider) != null;
    if (status == CoreStatus.disconnected && !hasIssue) {
      return true;
    }
    if (_bindingOperationInProgress) {
      return !hasIssue;
    }
    _bindingOperationInProgress = true;
    try {
      final check = await _checkNetworkBinding();
      if (check.isHealthy) {
        if (hasIssue) {
          await _resumeAfterBindingFailure();
        }
        return true;
      }
      await _stopForBindingFailure(check);
      return false;
    } finally {
      _bindingOperationInProgress = false;
    }
  }

  Future<NetworkBindingCheck> _checkNetworkBinding() async {
    if (!system.isWindows) {
      return const NetworkBindingCheck();
    }
    final config = ref.read(patchClashConfigProvider);
    try {
      return await checkNetworkBinding(config: config);
    } catch (error) {
      commonPrint.log(
        'network binding check failed: $error',
        logLevel: LogLevel.error,
      );
      final requiredNames = requiredNetworkInterfaceNames(config: config);
      final selectionMissing =
          config.interfaceNameMode == InterfaceNameMode.custom &&
          config.interfaceName.trim().isEmpty;
      return NetworkBindingCheck(
        selectionMissing: selectionMissing,
        unavailableNames: selectionMissing ? const [] : requiredNames,
      );
    }
  }

  void _rememberBindingRecoveryIntent() {
    if (_bindingRecoveryRequested) {
      return;
    }
    _bindingRecoveryRequested =
        ref.read(isStartProvider) ||
        ref.read(appSettingProvider).autoRun ||
        ref.read(setupActionProvider.notifier).wantsRunning;
  }

  Future<void> _stopForBindingFailure(NetworkBindingCheck check) async {
    _showBindingIssue(check);
    _rememberBindingRecoveryIntent();
    if (_bindingFailureApplied) {
      return;
    }
    _bindingFailureApplied = true;
    _showBindingBanner(check);
    final wasRunning =
        ref.read(coreStatusProvider) == CoreStatus.connected &&
        ref.read(isStartProvider);
    if (!wasRunning) {
      return;
    }
    try {
      await ref.read(setupActionProvider.notifier).setRunning(false);
    } catch (error) {
      commonPrint.log(
        'stop listener after network binding failure: $error',
        logLevel: LogLevel.error,
      );
    }
  }

  Future<void> _resumeAfterBindingFailure() async {
    final shouldRun = _bindingRecoveryRequested;
    if (ref.read(coreStatusProvider) != CoreStatus.connected) {
      await startCore();
    }
    if (ref.read(coreStatusProvider) != CoreStatus.connected) {
      return;
    }
    final setup = ref.read(setupActionProvider.notifier);
    try {
      if (shouldRun) {
        if (!await setup.setRunning(true, initialize: true)) {
          return;
        }
      } else if (!await setup.inputsApplied()) {
        if (!await setup.applyProfile(force: true)) {
          return;
        }
      }
    } catch (error) {
      commonPrint.log(
        'resume after network binding failure: $error',
        logLevel: LogLevel.error,
      );
      return;
    }
    ref.read(networkBindingFailureProvider.notifier).clear();
    _bindingRecoveryRequested = false;
    _bindingFailureApplied = false;
  }

  void _showBindingIssue(NetworkBindingCheck check) {
    final issue = check.selectionMissing
        ? const NetworkBindingIssue.notSelected()
        : NetworkBindingIssue.unavailable(check.unavailableNames);
    ref.read(networkBindingFailureProvider.notifier).show(issue);
  }

  void _showBindingBanner(NetworkBindingCheck check) {
    final message = check.selectionMissing
        ? currentAppLocalizations.networkInterfaceNotSelected
        : currentAppLocalizations.networkInterfaceUnavailable(
            check.unavailableNames.join(', '),
          );
    dialogs.showBanner(message, level: BannerLevel.error);
  }

  Future<void> crash() async {
    await _core.api.debugCrash();
  }

  /// Completes with the final outcome of the restart this call joined.
  Future<bool> restartCore() =>
      ref.read(setupActionProvider.notifier).restartCore();

  /// A restart's step that replaces the Core; false when a newer operation
  /// superseded it.
  Future<bool> _relaunch() async {
    // Only then, so a restart of a lost Core is asked for at once.
    if (ref.read(coreStatusProvider) == CoreStatus.connected) {
      await ref.read(usageActionProvider.notifier).collectLast();
    }
    ref.read(coreStatusProvider.notifier).value = CoreStatus.connecting;
    return _applyLifecycleResult(await restartLifecycle(), statusFirst: true);
  }
}
