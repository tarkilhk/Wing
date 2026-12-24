import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/provider_inventory.dart';
import '../models/provider_device_sign_in.dart';
import 'administration_repository.dart';
import 'oauth_loopback.dart';
import 'workspace_connection_failure.dart';

/// Owns one captured provider OAuth attempt (device-code or PKCE), its timers,
/// optional phone loopback listener, and exact cleanup identity.
/// A start with unknown delivery has no recoverable session ID in stock and
/// cannot be repeated automatically. No credential/runtime cache is introduced.
class ProviderDeviceSignInSession extends ChangeNotifier {
  ProviderDeviceSignInSession(
    this.profile,
    this.target, {
    this.bindLoopback = OAuthLoopback.bind,
  }) {
    if (target.id.isEmpty || target.name.isEmpty) {
      throw ArgumentError.value(target);
    }
    profile.server.retain();
  }

  ProviderDeviceSession? get session => _session;
  ProviderDeviceStatus? get status => _status;
  String? get error => _error;
  String? get accountEmail => _accountEmail;
  String? get cliMessage => _cliMessage;
  String? get account => _account ?? target.account;
  Uri? get authUrl => _cliAuthUrl ?? _session?.authUrl;
  Uri? get callbackUrl => _cliCallbackUrl ?? _session?.callbackUri;
  Uri? get openUrl =>
      _cliAuthUrl ?? _cliCallbackUrl ?? _session?.verificationUrl;
  bool get isPkce => target.isPkce;
  bool get isCliLogin => target.isCliLogin;
  bool get manualOnly => _manualOnly;
  bool get callbackAccepted => _callbackAccepted;
  bool get starting => _starting;
  bool get polling => _polling;
  bool get submitting => _submitting;
  bool get cancelling => _cancelling;
  bool get busy => _starting || _polling || _submitting || _cancelling;
  bool get unknownStart => _unknownStart;
  final ProfileAdministration profile;
  final ProviderSignInTarget target;
  final OAuthLoopbackFactory bindLoopback;
  ProviderDeviceSession? _session;
  ProviderDeviceStatus? _status;
  String? _error;
  String? _accountEmail;
  String? _cliMessage;
  String? _account;
  Uri? _cliAuthUrl;
  Uri? _cliCallbackUrl;
  OAuthLoopback? _listener;
  bool _starting = false,
      _polling = false,
      _submitting = false,
      _cancelling = false,
      _manualOnly = false,
      _callbackAccepted = false,
      _unknownStart = false,
      _pollBlocked = false,
      _disposed = false,
      _cleanupPending = false;
  Object? _pollOperation, _submitOperation, _cancelOperation;
  int _generation = 0;
  Timer? _timer, _deadlineTimer;
  Future<void> _cleanup = Future.value();
  Future<void> get cleanup => _cleanup;
  bool get pending =>
      _session != null && _status == ProviderDeviceStatus.pending;
  bool get showStart =>
      !pending && !_unknownStart && _status != ProviderDeviceStatus.approved;
  bool get canStart =>
      !_disposed &&
      !busy &&
      !pending &&
      !_unknownStart &&
      !_cleanupPending &&
      _status != ProviderDeviceStatus.approved;
  bool get canRecover => !_disposed && pending && !busy && !_pollBlocked;
  bool get canSubmit =>
      !_disposed &&
      pending &&
      (isPkce || isCliLogin) &&
      !_starting &&
      !_submitting &&
      !_cancelling &&
      !_callbackAccepted;
  bool get canClose => !_disposed && !busy;
  bool get statusIsError => {
    ProviderDeviceStatus.error,
    ProviderDeviceStatus.denied,
    ProviderDeviceStatus.expired,
    ProviderDeviceStatus.cancelled,
  }.contains(_status);
  String get statusLabel => _status?.name ?? (_unknownStart ? 'unknown' : '');
  void _changed() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  bool _owns(int generation) => !_disposed && generation == _generation;
  String get _providerPath =>
      'providers/oauth/${Uri.encodeComponent(target.id)}';

  Future<void> _closeListener() async {
    final listener = _listener;
    _listener = null;
    if (listener != null) {
      try {
        await listener.close();
      } catch (_) {
        // Closing an expired/already-closed socket never blocks settlement.
      }
    }
  }

  Future<void> start({String? account}) async {
    if (!canStart) {
      return;
    }
    final generation = ++_generation;
    var dispatchActive = true, dispatched = false;
    final effectiveAccount =
        (account ?? target.account)?.trim().isNotEmpty == true
        ? (account ?? target.account)!.trim()
        : 'primary';
    _starting = true;
    _error = null;
    _accountEmail = null;
    _cliMessage = null;
    _cliAuthUrl = null;
    _cliCallbackUrl = null;
    _account = isCliLogin ? effectiveAccount : null;
    _callbackAccepted = false;
    _manualOnly = false;
    _changed();
    profile.server.retain();
    try {
      await _closeListener();
      await profile.requireProfile();
      if (!_owns(generation)) {
        return;
      }
      final response = await profile.server.ownedMutation(
        'POST',
        '$_providerPath/start',
        {'profile': profile.name},
        {
          'profile': profile.name,
          if (isCliLogin) 'account': effectiveAccount,
        },
        () => dispatchActive && _owns(generation),
        () => dispatched = true,
      );
      // Parse before publication: even a retired route must release a known
      // returned attempt, never turn it into another route's live sign-in.
      final identity = ProviderDeviceSession.returnedIdentity(response);
      final ProviderDeviceSession returned;
      try {
        returned = ProviderDeviceSession.fromStart(
          response,
          DateTime.now(),
          expectedFlow: target.flow,
        );
      } catch (_) {
        if (identity != null) {
          try {
            await _cancelIdentity(identity);
          } catch (_) {
            // Display rejection remains unconfirmed. No cleanup result grants
            // replay or publication authority, including on a retired route.
          }
        }
        rethrow;
      }
      if (!_owns(generation)) {
        await _cancelIdentity(returned.id);
        return;
      }
      OAuthLoopback? listener;
      var manualOnly = false;
      if (returned.isPkce) {
        final callback = returned.callbackUri;
        if (OAuthLoopback.isPhoneLoopback(callback)) {
          try {
            listener = await bindLoopback(
              callback!,
              (uri) => submitCallback(uri.toString()),
            );
          } catch (_) {
            // Port collision or same-host Hermes listener: keep the session
            // usable via manual callback URL paste and server polling.
            manualOnly = true;
          }
        } else {
          manualOnly = true;
        }
        if (!_owns(generation)) {
          if (listener != null) {
            await listener.close();
          }
          await _cancelIdentity(returned.id);
          return;
        }
      }
      _listener = listener;
      _manualOnly = manualOnly;
      _session = returned;
      if (returned.isCliLogin) {
        _cliAuthUrl = returned.authUrl;
        _cliCallbackUrl = returned.callbackUri;
        if (returned.account != null) {
          _account = returned.account;
        }
      }
      _status = ProviderDeviceStatus.pending;
      _unknownStart = false;
      _pollBlocked = false;
      _deadlineTimer?.cancel();
      _deadlineTimer = Timer(
        returned.deadline.difference(DateTime.now()),
        _expire,
      );
      _schedule();
    } catch (failure) {
      if (_owns(generation)) {
        _unknownStart = dispatched;
        _error = dispatched
            ? 'Sign-in start could not be confirmed. Do not start another attempt here; check provider status before reopening.'
            : administrationError(failure, writing: true);
      }
    } finally {
      dispatchActive = false;
      profile.server.release();
      if (_owns(generation)) {
        _starting = false;
        _changed();
      }
    }
  }

  /// Validates and relays a PKCE callback URL (from the phone loopback listener
  /// or manual paste) to stock `POST /api/providers/oauth/{id}/submit`.
  Future<bool> submitCallback(String input) async {
    if (!canSubmit) {
      return false;
    }
    final owned = _session!;
    if (!DateTime.now().isBefore(owned.deadline)) {
      _expire();
      return false;
    }
    final validated = owned.validateCallbackInput(input);
    if (validated == null) {
      _error = owned.isCliLogin
          ? 'Enter the sign-in code requested by the CLI.'
          : owned.callbackUri != null
          ? 'Paste the complete callback URL from this sign-in attempt.'
          : 'Enter the authorization code or callback URL from this sign-in attempt.';
      _changed();
      return false;
    }
    final generation = _generation;
    final operation = _submitOperation = Object();
    var dispatchActive = true;
    _timer?.cancel();
    _submitting = true;
    _error = null;
    _changed();
    profile.server.retain();
    try {
      await profile.requireProfile();
      if (!_owns(generation) || !identical(owned, _session)) {
        return false;
      }
      final response = await profile.server.ownedMutation(
        'POST',
        '$_providerPath/submit',
        {'profile': profile.name},
        {'session_id': owned.id, 'code': validated},
        () => dispatchActive && _owns(generation) && identical(owned, _session),
        () {},
      );
      final outcome = owned.outcomeFromSubmit(response);
      if (outcome.status == ProviderDeviceStatus.approved) {
        profile.server.notifyProfileMutation(profile.name, const {
          ProfileHealthMutation.providerAccess,
        });
      }
      if (!_owns(generation) || !identical(owned, _session)) {
        return false;
      }
      _status = outcome.status;
      if (outcome.accountEmail != null) {
        _accountEmail = outcome.accountEmail;
      }
      if (owned.isCliLogin) {
        if (outcome.authUrl != null) {
          _cliAuthUrl = outcome.authUrl;
        }
        if (outcome.callbackUrl != null) {
          _cliCallbackUrl = outcome.callbackUrl;
        }
        if (outcome.cliMessage != null) {
          _cliMessage = outcome.cliMessage;
        }
        if (outcome.account != null) {
          _account = outcome.account;
        }
        if (outcome.authUrl != null ||
            outcome.callbackUrl != null ||
            outcome.account != null) {
          _session = owned.withCliUrls(
            authUrl: outcome.authUrl,
            callbackUrl: outcome.callbackUrl,
            account: outcome.account,
          );
        }
      }
      _pollBlocked = false;
      if (outcome.status == ProviderDeviceStatus.approved) {
        _generation++;
        _callbackAccepted = true;
        _error = null;
        _deadlineTimer?.cancel();
        await _closeListener();
      } else if (outcome.status == ProviderDeviceStatus.pending) {
        _error = null;
      } else {
        _generation++;
        _callbackAccepted = true;
        _error = outcome.message;
        _deadlineTimer?.cancel();
        await _closeListener();
      }
      return true;
    } catch (failure) {
      if (_owns(generation) && identical(owned, _session)) {
        _error = administrationError(failure, writing: true);
      }
      return false;
    } finally {
      dispatchActive = false;
      profile.server.release();
      if (identical(_submitOperation, operation)) {
        _submitOperation = null;
        if (!_disposed) {
          _submitting = false;
          if (_owns(generation) &&
              identical(owned, _session) &&
              pending &&
              !_pollBlocked) {
            _schedule();
          }
          _changed();
        }
      }
    }
  }

  void _expire() {
    if (_disposed || !pending) {
      return;
    }
    _generation++;
    _timer?.cancel();
    _timer = null;
    _status = ProviderDeviceStatus.expired;
    unawaited(_closeListener());
    // An accepted manual cancellation already owns this exact cleanup. Expiry
    // retires publication, but neither duplicates its DELETE nor its lease.
    if (!_cancelling) {
      _releaseKnown(_session!);
    }
    _changed();
  }

  void _schedule() {
    _timer?.cancel();
    if (!_disposed && pending && !_submitting) {
      _timer = Timer(_session!.pollInterval, poll);
    }
  }

  Future<void> poll() async {
    if (_disposed || !pending || busy) {
      return;
    }
    final owned = _session!;
    if (!DateTime.now().isBefore(owned.deadline)) {
      _expire();
      return;
    }
    final generation = _generation;
    final operation = _pollOperation = Object();
    _timer?.cancel();
    _polling = true;
    _changed();
    try {
      final response = await profile.read(
        '$_providerPath/poll/${Uri.encodeComponent(owned.id)}',
      );
      final outcome = owned.outcomeFromPoll(response);
      if (!_owns(generation) || !identical(owned, _session) || !pending) {
        return;
      }
      if (_submitting && outcome.status == ProviderDeviceStatus.pending) {
        return;
      }
      _status = outcome.status;
      if (outcome.accountEmail != null) {
        _accountEmail = outcome.accountEmail;
      }
      if (owned.isCliLogin) {
        if (outcome.authUrl != null) {
          _cliAuthUrl = outcome.authUrl;
        }
        if (outcome.callbackUrl != null) {
          _cliCallbackUrl = outcome.callbackUrl;
        }
        if (outcome.cliMessage != null) {
          _cliMessage = outcome.cliMessage;
        }
        if (outcome.account != null) {
          _account = outcome.account;
        }
        if (outcome.authUrl != null ||
            outcome.callbackUrl != null ||
            outcome.account != null) {
          _session = owned.withCliUrls(
            authUrl: outcome.authUrl,
            callbackUrl: outcome.callbackUrl,
            account: outcome.account,
          );
        }
      }
      _pollBlocked = false;
      _error = outcome.status == ProviderDeviceStatus.error
          ? outcome.message
          : null;
      if (pending) {
        _schedule();
      } else {
        _deadlineTimer?.cancel();
        unawaited(_closeListener());
        if (outcome.status == ProviderDeviceStatus.approved) {
          profile.server.notifyProfileMutation(profile.name, const {
            ProfileHealthMutation.providerAccess,
          });
        }
      }
    } catch (failure) {
      if (_owns(generation) && !_submitting) {
        _error = administrationError(failure);
        _pollBlocked = !isTemporaryWorkspaceFailure(failure);
      }
    } finally {
      if (identical(_pollOperation, operation)) {
        _pollOperation = null;
        if (!_disposed) {
          _polling = false;
          _changed();
        }
      }
    }
  }

  /// Each caller captured this exact identity from the current start response
  /// or an owned attempt. Cleanup drains its retained lease after route expiry.
  Future<void> _cancelIdentity(String identity) async {
    var dispatchActive = true;
    try {
      await profile.requireProfile();
      final result = await profile.server.ownedMutation(
        'DELETE',
        'providers/oauth/sessions/${Uri.encodeComponent(identity)}',
        {'profile': profile.name},
        const {},
        () => dispatchActive,
        () {},
      );
      if (result['ok'] != true || result['session_id'] != identity) {
        throw const AdministrationFailure(
          'Cancellation could not be confirmed. Retry before closing.',
        );
      }
    } finally {
      dispatchActive = false;
    }
  }

  Future<bool> cancel() {
    if (!canClose) {
      return Future.value(false);
    }
    if (!pending) {
      return Future.value(true);
    }
    final owned = _session!, generation = _generation;
    final operation = _cancelOperation = Object();
    _timer?.cancel();
    _cancelling = true;
    _cleanupPending = true;
    _error = null;
    _changed();
    profile.server.retain();
    final completion = (() async {
      try {
        // Expiry/disposal shares this cleanup and its lease. Generation only
        // controls publication; operation identity owns settlement occupancy.
        await _cancelIdentity(owned.id);
        if (!_owns(generation)) {
          return false;
        }
        _status = ProviderDeviceStatus.cancelled;
        _deadlineTimer?.cancel();
        await _closeListener();
        return true;
      } catch (_) {
        if (_owns(generation)) {
          _error = 'Cancellation could not be confirmed. Retry before closing.';
        } else if (!_disposed &&
            identical(_cancelOperation, operation) &&
            _status == ProviderDeviceStatus.expired) {
          // A deadline does not establish that the accepted DELETE succeeded.
          _unknownStart = true;
          _error =
              'Sign-in cleanup could not be confirmed. Check provider status before reopening.';
        }
        return false;
      } finally {
        profile.server.release();
        if (identical(_cancelOperation, operation)) {
          _cancelOperation = null;
          _cancelling = false;
          _cleanupPending = false;
          if (!_disposed) {
            _changed();
          }
        }
      }
    })();
    _cleanup = completion.then<void>((_) {});
    return completion;
  }

  void browserUnavailable() {
    if (_disposed) {
      return;
    }
    _error = (isPkce || isCliLogin)
        ? 'Could not open the sign-in page. Try again.'
        : 'Could not open the browser. Try opening the sign-in address below.';
    _changed();
  }

  void _releaseKnown(ProviderDeviceSession owned) {
    _cleanupPending = true;
    profile.server.retain();
    _cleanup = (() async {
      try {
        await _cancelIdentity(owned.id);
      } catch (_) {
        // A client deadline is not evidence that the server stopped its worker.
        // Unknown cleanup cannot authorize an overlapping attempt on this route.
        if (!_disposed) {
          _unknownStart = true;
          _error =
              'Sign-in cleanup could not be confirmed. Check provider status before reopening.';
        }
      } finally {
        profile.server.release();
        _cleanupPending = false;
        _changed();
      }
    })();
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    final owned = pending && !_cancelling ? _session : null;
    _disposed = true;
    _generation++;
    _timer?.cancel();
    _deadlineTimer?.cancel();
    unawaited(_closeListener());
    if (owned != null) {
      _releaseKnown(owned);
    }
    profile.server.release();
    super.dispose();
  }
}
