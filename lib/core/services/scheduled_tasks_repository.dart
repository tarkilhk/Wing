import 'package:uuid/uuid.dart';

import '../models/scheduled_task.dart';
import '../models/scheduled_task_edit.dart';
import 'administration_repository.dart';
import 'bots_repository.dart';
import 'connection_manager.dart' show DashboardHttpException;

/// A request refused before any task mutation was dispatched.
class TaskPreflightFailure extends AdministrationFailure {
  const TaskPreflightFailure(super.message);
}

class TaskEditConflict extends TaskPreflightFailure {
  TaskEditConflict(Iterable<String> fields)
    : fields = List.unmodifiable(fields),
      super(
        'This task changed on Hermes. Your edits are kept. Review the changed fields before saving again.',
      );
  final List<String> fields;
}

/// A dispatched request whose response cannot establish the intended outcome.
class TaskMutationUncertain implements Exception {
  const TaskMutationUncertain();
}

class ScheduledTasksRepository {
  ScheduledTasksRepository(this.profile);
  final ProfileAdministration profile;
  String path(String id) => 'cron/jobs/${Uri.encodeComponent(id)}';
  ScheduledTask _task(Map<String, dynamic> value, {String? id}) {
    final task = ScheduledTask.fromJson(value);
    if (task.profileName != profile.name || id != null && task.id != id) {
      throw const FormatException('Scheduled task ownership did not match');
    }
    return task;
  }

  ScheduledTask _mutationResult(Map<String, dynamic> value, {String? id}) {
    try {
      return _task(value, id: id);
    } on FormatException {
      throw const TaskMutationUncertain();
    }
  }

  Future<List<ScheduledTask>> list() async {
    final tasks = administrationRows(
      (await profile.read('cron/jobs'))['data'],
    ).map((value) => _task(value)).toList();
    if (tasks.map((task) => task.id).toSet().length != tasks.length) {
      throw const FormatException('Ambiguous scheduled task membership');
    }
    return tasks;
  }

  Future<ScheduledTask> _requireMember(String id) async {
    try {
      final current = (await list()).where((task) => task.id == id).firstOrNull;
      if (current == null) {
        throw const TaskPreflightFailure(
          'This task is no longer available in this profile. Refresh before trying again.',
        );
      }
      return current;
    } on TaskPreflightFailure {
      rethrow;
    } catch (_) {
      throw const TaskPreflightFailure(
        'Task ownership could not be checked. Refresh before trying again.',
      );
    }
  }

  Future<ScheduledTask> get(String id) async =>
      _task(await profile.read(path(id)), id: id);
  Future<ScheduledTask> create(Map<String, dynamic> values) async {
    final result = _mutationResult(
      await profile.write('POST', 'cron/jobs', values),
    );
    _verifyOutputWrapping(result, values['wrap_response']);
    return result;
  }

  /// Creates a routine in paused state using the dedicated stock paused-draft
  /// route (`GET` + `POST /api/cron/jobs/paused/{draft_id}`). Fails closed on
  /// 404/409 and never falls back to `POST /api/cron/jobs`.
  Future<ScheduledTask> createPausedTask(
    Map<String, dynamic> values, {
    String? draftId,
  }) async {
    final id = (draftId ?? const Uuid().v4()).trim();
    if (id.isEmpty) {
      throw const TaskPreflightFailure('Invalid paused draft identifier.');
    }
    final endpoint = 'cron/jobs/paused/${Uri.encodeComponent(id)}';
    await profile.requireProfile();

    final target = await _runPausedDraftRequest(() => profile.read(endpoint));

    final expectedProfile = target['profile'];
    final expectedInstall = target['install_id'];
    if (expectedProfile is! String ||
        expectedProfile.trim().isEmpty ||
        expectedInstall is! String ||
        expectedInstall.trim().isEmpty) {
      throw const TaskPreflightFailure(
        'Could not verify the target server and profile for paused creation.',
      );
    }
    if (expectedProfile != profile.name) {
      throw const TaskPreflightFailure(
        'The target profile changed before saving. Refresh and try again.',
      );
    }

    final response = await _runPausedDraftRequest(
      () => profile.server.request(
        'POST',
        endpoint,
        {
          'profile': profile.name,
          'expected_profile': expectedProfile,
          'expected_install': expectedInstall,
        },
        {...values, 'paused': true, 'profile': profile.name},
      ),
    );
    if (response['ok'] == false && response['confirm_required'] != true) {
      throw AdministrationFailure.rejected(response);
    }
    final result = _mutationResult(response);
    _verifyOutputWrapping(result, values['wrap_response']);
    if (result.enabled) {
      throw const TaskMutationUncertain();
    }
    return result;
  }

  Future<Map<String, dynamic>> _runPausedDraftRequest(
    Future<Map<String, dynamic>> Function() action,
  ) async {
    try {
      return await action();
    } on DashboardHttpException catch (error) {
      if (error.statusCode == 404) {
        throw const TaskPreflightFailure(
          'This Hermes server does not support saving paused tasks. Update Hermes or create the task normally.',
        );
      }
      if (error.statusCode == 409) {
        throw const TaskPreflightFailure(
          'The target server or profile changed before saving. Refresh and try again.',
        );
      }
      rethrow;
    }
  }

  void _verifyOutputWrapping(ScheduledTask result, Object? requested) {
    if (result.data['wrap_response'] != requested) {
      throw const TaskMutationUncertain();
    }
  }

  static const _exactProfileQuery = <String, String>{'exact_profile': 'true'};

  Future<ScheduledTask> update(TaskEditIntent intent) async {
    final baseline = intent.baseline;
    if (baseline.profileName != profile.name) {
      throw const TaskPreflightFailure('The task belongs to another profile.');
    }
    final id = baseline.id;
    final current = await _requireMember(id);
    final resolution = intent.resolve(current);
    if (resolution.conflicts.isNotEmpty) {
      throw TaskEditConflict(resolution.conflicts);
    }
    final updates = resolution.updates;
    if (updates.isEmpty) return current;
    final result = _mutationResult(
      await profile.write(
        'PUT',
        path(id),
        {'updates': updates},
        _exactProfileQuery,
      ),
      id: id,
    );
    for (final key in ['name', 'prompt', 'deliver', 'model', 'provider']) {
      if (!updates.containsKey(key) || key == 'name' && updates[key] == '') {
        continue;
      }
      if (result.text(key) != (updates[key] ?? '')) {
        throw const TaskMutationUncertain();
      }
    }
    for (final key in ['timezone', 'grace_minutes', 'catch_up']) {
      if (updates.containsKey(key) && result.data[key] != updates[key]) {
        throw const TaskMutationUncertain();
      }
    }
    if (updates.containsKey('wrap_response')) {
      _verifyOutputWrapping(result, updates['wrap_response']);
    }
    return result;
  }

  Future<ScheduledTask> action(String id, String action) async {
    if (!const {'pause', 'resume', 'trigger'}.contains(action)) {
      throw ArgumentError.value(action);
    }
    await _requireMember(id);
    return _mutationResult(
      await profile.write(
        'POST',
        '${path(id)}/$action',
        const {},
        _exactProfileQuery,
      ),
      id: id,
    );
  }

  Future<TaskCancellation> cancel(String id) async {
    await _requireMember(id);
    final result = await profile.write(
      'POST',
      '${path(id)}/cancel',
      const {},
      _exactProfileQuery,
    );
    final requested = result['cancelled'], execution = result['execution_id'];
    if (result['success'] != true ||
        result['job_id'] != id ||
        requested is! bool ||
        (requested
            ? execution is! String || execution.isEmpty
            : execution != null)) {
      throw const TaskMutationUncertain();
    }
    return TaskCancellation(requested, execution as String?);
  }

  Future<void> delete(String id) async {
    await _requireMember(id);
    final result = await profile.write(
      'DELETE',
      path(id),
      const {},
      _exactProfileQuery,
    );
    if (result['ok'] != true) {
      throw const TaskMutationUncertain();
    }
  }

  Future<List<TaskRun>> runs(String id, {int limit = 20}) async {
    await _requireMember(id);
    final rows = administrationRows(
      (await profile.read('${path(id)}/runs', {
        'limit': limit.clamp(1, 100).toString(),
      }))['runs'],
    );
    if (rows.any(
      (row) => row.containsKey('profile') && row['profile'] != profile.name,
    )) {
      throw const FormatException('Task run ownership did not match');
    }
    return rows.map(TaskRun.fromJson).toList();
  }

  // Discovery describes the connected server's gateway destinations, not a
  // fabricated inventory of per-profile channels.
  Future<List<TaskDeliveryTarget>> destinations() async => administrationRows(
    (await profile.read('cron/delivery-targets'))['targets'],
  ).map(TaskDeliveryTarget.fromJson).toList();

  Future<List<TaskDeliveryTarget>> roomDestinations() async {
    final server = profile.server;
    final rooms = await BotsRepository.readRoomCatalog(
      read: (name, method, params) => server.profile(name).rpc(method, params),
      scope: server.profile('default').scope,
      instance: server.connectionLabel,
    );
    return List.unmodifiable([
      for (final room in rooms)
        TaskDeliveryTarget.room(
          id: 'room:${room.id}@${room.scope.profileName}',
          name: room.name,
        ),
    ]);
  }

  Future<List<TaskTemplate>> templates() async => administrationRows(
    (await profile.read('cron/blueprints'))['blueprints'],
  ).map(TaskTemplate.fromJson).toList();

  /// Reads recent saved session messages for a conversation-backed routine run.
  Future<Map<String, dynamic>> readRunMessages(String sessionId) =>
      profile.read(
        'sessions/${Uri.encodeComponent(sessionId)}/messages',
        const {
          'limit': '24',
          'offset': '0',
          'order': 'latest',
          'include_compacted': 'true',
          'inline_images': 'false',
        },
      );

  Future<ScheduledTask> instantiate(
    TaskTemplate template,
    Map<String, String> values,
  ) async => _mutationResult(
    await profile.write('POST', 'cron/blueprints/instantiate', {
      'blueprint': template.key,
      'values': values,
    }),
  );
}
