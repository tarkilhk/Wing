import 'dart:convert';

import 'group_notification.dart';
import 'hermes_profile.dart';
import 'profile_session_key.dart';

/// The scoped chat or room a notification can open, independent of its text.
sealed class NotificationTarget {
  const NotificationTarget();

  WorkspaceScope get scope;

  factory NotificationTarget.fromJson(Map<String, dynamic> value) =>
      value.containsKey('room')
      ? NotificationRoomTarget(GroupNotificationTarget.fromJson(value))
      : ChatNotificationTarget(ProfileSessionKey.fromJson(value));

  static NotificationTarget parse(String payload) =>
      NotificationTarget.fromJson(decode(payload));

  static Map<String, dynamic> decode(String payload) {
    final value = jsonDecode(payload);
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid notification payload');
    }
    return value;
  }
}

final class ChatNotificationTarget extends NotificationTarget {
  const ChatNotificationTarget(this.key);

  final ProfileSessionKey key;

  @override
  WorkspaceScope get scope => key.workspace;
}

final class NotificationRoomTarget extends NotificationTarget {
  const NotificationRoomTarget(this.room);

  final GroupNotificationTarget room;

  @override
  WorkspaceScope get scope => room.scope;
}
