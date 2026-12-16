part of '../action.dart';

Future<String?> _windowsInterfaceError(
  PatchClashConfig config,
  TailscaleProps tailscale,
) async {
  if (!system.isWindows) {
    return null;
  }
  final check = await checkNetworkBinding(config: config, tailscale: tailscale);
  return _networkBindingMessage(check);
}

String? _networkBindingMessage(NetworkBindingCheck check) {
  if (check.isHealthy) {
    return null;
  }
  if (check.tailscaleSelectionMissing) {
    return currentAppLocalizations.tailscaleInterfaceRequired;
  }
  if (check.tailscaleDialerProxyConflict) {
    return currentAppLocalizations.tailscaleDialerProxyNotAllowed;
  }
  if (check.selectionMissing) {
    return currentAppLocalizations.networkInterfaceNotSelected;
  }
  return currentAppLocalizations.networkInterfaceUnavailable(
    check.unavailableNames.join(', '),
  );
}

@Riverpod(keepAlive: true)
class CoreAction extends _$CoreAction {
  CoreController get _core => ref.read(coreHandlerProvider);

  int _requestedRestartRevision = 0;
  Future<bool>? _restartOperation;
  bool _bindingOperationInProgress = false;
  bool _bindingRecoveryRequested = false;

  @override
  void build() {}

  Future<void> initCore() async {
    final isInit = await _core.isInit;

    final version = ref.read(versionProvider);
    if (!isInit) {
      await _core.init(version);
    } else {
      await ref.read(proxiesActionProvider.notifier).updateGroups();
      await ref.read(providersProvider.notifier).syncProviders();
    }
  }

  Future<void> startCore() async {
    ref.read(coreStatusProvider.notifier).value = CoreStatus.connecting;
    try {
      final bindingCheck = await _checkNetworkBinding();
      if (!bindingCheck.isHealthy) {
        _showBindingIssue(bindingCheck);
        _bindingRecoveryRequested |=
            ref.read(isStartProvider) || ref.read(appSettingProvider).autoRun;
        ref.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
        _showBindingBanner(bindingCheck);
        return;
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
    final reason = userFacingErrorMessage(error, currentAppLocalizations);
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

  // Application exit closes the controller. A lost required interface stops
  // it, falling back to close when process ownership cannot be released.
  // statusFirst lets onCrash catch a crash during initCore itself (it
  // early-returns unless status is connected).
  Future<bool> _applyLifecycleResult(
    CoreLifecycleResult result, {
    bool statusFirst = false,
  }) async {
    if (result.outcome == CoreLifecycleOutcome.superseded) {
      return false;
    }
    if (statusFirst) {
      ref.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      await initCore();
    } else {
      await initCore();
      ref.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    }
    if (rsFeature && ref.read(patchClashConfigProvider).mitm.enable) {
      unawaited(ref.read(mitmTrustStateProvider.notifier).refresh());
    }
    return true;
  }

  Future<void> closeConnection(String id) async {
    await _core.closeConnection(id);
  }

  Future<void> closeConnections() async {
    await _core.closeConnections();
  }

  Future<void> reportNetworkChange() async {
    if (system.isWindows && !await enforceNetworkBinding()) {
      return;
    }
    if (ref.read(coreStatusProvider) != CoreStatus.connected) {
      return;
    }
    try {
      await _core.reportNetworkChange();
    } catch (error) {
      commonPrint.log(
        'reportNetworkChange error: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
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

  Future<void> forceGc() async {
    await _core.forceGc();
  }

  Future<void> crash() async {
    await _core.crash();
  }

  Future<bool> restartCore() {
    _requestedRestartRevision++;
    final activeOperation = _restartOperation;
    if (activeOperation != null) {
      return activeOperation;
    }

    final operation = _runRestartWorker();
    _restartOperation = operation;
    return operation;
  }

  @protected
  Future<String?> windowsInterfaceError() async {
    final check = await _checkNetworkBinding();
    return _networkBindingMessage(check);
  }

  Future<NetworkBindingCheck> _checkNetworkBinding() async {
    if (!system.isWindows) {
      return const NetworkBindingCheck();
    }
    final config = ref.read(patchClashConfigProvider);
    final tailscale = ref.read(tailscaleSettingProvider);
    try {
      return await checkNetworkBinding(config: config, tailscale: tailscale);
    } catch (error) {
      commonPrint.log(
        'network binding check failed: $error',
        logLevel: LogLevel.error,
      );
      final requiredNames = requiredNetworkInterfaceNames(
        config: config,
        tailscale: tailscale,
      );
      final tailscaleInterface = tailscale.interfaceName.trim();
      final tailscaleSelectionMissing =
          tailscale.enabled && tailscaleInterface.isEmpty;
      final tailscaleDialerProxyConflict =
          tailscale.enabled &&
          tailscaleInterface.isNotEmpty &&
          tailscale.dialerProxy.trim().isNotEmpty;
      return NetworkBindingCheck(
        tailscaleSelectionMissing: tailscaleSelectionMissing,
        tailscaleDialerProxyConflict: tailscaleDialerProxyConflict,
        selectionMissing:
            !tailscaleSelectionMissing &&
            !tailscaleDialerProxyConflict &&
            config.interfaceNameMode == InterfaceNameMode.custom &&
            config.interfaceName.trim().isEmpty,
        unavailableNames:
            tailscaleSelectionMissing || tailscaleDialerProxyConflict
            ? const []
            : requiredNames,
      );
    }
  }

  void _showBindingIssue(NetworkBindingCheck check) {
    final issue = check.tailscaleSelectionMissing
        ? const NetworkBindingIssue.tailscaleNotSelected()
        : check.tailscaleDialerProxyConflict
        ? const NetworkBindingIssue.tailscaleDialerProxy()
        : check.selectionMissing
        ? const NetworkBindingIssue.notSelected()
        : NetworkBindingIssue.unavailable(check.unavailableNames);
    ref.read(networkBindingFailureProvider.notifier).show(issue);
  }

  void _showBindingBanner(NetworkBindingCheck check) {
    final message = _networkBindingMessage(check);
    if (message != null) {
      dialogs.showBanner(message, level: BannerLevel.error);
    }
  }

  Future<void> _stopForBindingFailure(NetworkBindingCheck check) async {
    final alreadyStopped =
        ref.read(coreStatusProvider) == CoreStatus.disconnected &&
        ref.read(networkBindingFailureProvider) != null;
    _showBindingIssue(check);
    _bindingRecoveryRequested |=
        ref.read(isStartProvider) || ref.read(appSettingProvider).autoRun;
    ref.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    if (alreadyStopped) {
      return;
    }
    _showBindingBanner(check);
    try {
      await ref.read(setupActionProvider.notifier).setRunning(false);
    } catch (error) {
      commonPrint.log(
        'stop listener after network binding failure: $error',
        logLevel: LogLevel.error,
      );
    }
    try {
      await _core.stop();
    } catch (error) {
      commonPrint.log(
        'stop core after network binding failure: $error',
        logLevel: LogLevel.error,
      );
      try {
        await _core.close();
      } catch (closeError) {
        commonPrint.log(
          'close core after network binding failure: $closeError',
          logLevel: LogLevel.error,
        );
      }
    }
  }

  Future<void> _resumeAfterBindingFailure() async {
    final shouldRun = _bindingRecoveryRequested;
    await startCore();
    if (ref.read(coreStatusProvider) != CoreStatus.connected) {
      return;
    }
    if (shouldRun) {
      try {
        await ref
            .read(setupActionProvider.notifier)
            .setRunning(true, initialize: true);
      } catch (error) {
        commonPrint.log(
          'resume listener after network binding recovery: $error',
          logLevel: LogLevel.error,
        );
        return;
      }
    }
    ref.read(networkBindingFailureProvider.notifier).clear();
    _bindingRecoveryRequested = false;
  }

  Future<bool> _runRestartWorker() async {
    final setup = ref.read(setupActionProvider.notifier);
    var authorizedNow = false;
    try {
      final check = await _checkNetworkBinding();
      if (!check.isHealthy) {
        await _stopForBindingFailure(check);
        return false;
      }
      ref.read(coreStatusProvider.notifier).value = CoreStatus.connecting;
      authorizedNow = await setup._authorizeTunBeforeRestart();
      final result = await restartLifecycle();
      if (!await _applyLifecycleResult(result, statusFirst: true)) {
        return false;
      }

      var appliedRevision = 0;
      var applied = true;
      while (appliedRevision < _requestedRestartRevision) {
        final revision = _requestedRestartRevision;
        if (ref.read(setupActionProvider.notifier).wantsRunning) {
          applied = await ref
              .read(setupActionProvider.notifier)
              .setRunning(true, initialize: true);
        } else {
          applied = await ref
              .read(setupActionProvider.notifier)
              .applyProfile(force: true);
        }
        appliedRevision = revision;
      }
      return applied;
    } catch (error) {
      if (authorizedNow) {
        setup._forgetTunAuthorization();
      }
      _markStopped(error);
      rethrow;
    } finally {
      _restartOperation = null;
    }
  }
}
