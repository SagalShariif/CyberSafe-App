class UserSettings {
  final bool likeNotifications;
  final bool commentNotifications;
  final bool followNotifications;
  final bool messageNotifications;
  final bool privateAccount;
  final bool allowMessageRequests;
  final bool showSensitiveComments;

  const UserSettings({
    this.likeNotifications = true,
    this.commentNotifications = true,
    this.followNotifications = true,
    this.messageNotifications = true,
    this.privateAccount = false,
    this.allowMessageRequests = true,
    this.showSensitiveComments = false,
  });

  factory UserSettings.fromMap(Map<String, dynamic>? map) {
    if (map == null || map.isEmpty) return const UserSettings();
    return UserSettings(
      likeNotifications: map["likeNotifications"] as bool? ?? true,
      commentNotifications: map["commentNotifications"] as bool? ?? true,
      followNotifications: map["followNotifications"] as bool? ?? true,
      messageNotifications: map["messageNotifications"] as bool? ?? true,
      privateAccount: map["privateAccount"] as bool? ?? false,
      allowMessageRequests: map["allowMessageRequests"] as bool? ?? true,
      showSensitiveComments: map["showSensitiveComments"] as bool? ?? false,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      "likeNotifications": likeNotifications,
      "commentNotifications": commentNotifications,
      "followNotifications": followNotifications,
      "messageNotifications": messageNotifications,
      "privateAccount": privateAccount,
      "allowMessageRequests": allowMessageRequests,
      "showSensitiveComments": showSensitiveComments,
    };
  }

  UserSettings copyWith({
    bool? likeNotifications,
    bool? commentNotifications,
    bool? followNotifications,
    bool? messageNotifications,
    bool? privateAccount,
    bool? allowMessageRequests,
    bool? showSensitiveComments,
  }) {
    return UserSettings(
      likeNotifications: likeNotifications ?? this.likeNotifications,
      commentNotifications: commentNotifications ?? this.commentNotifications,
      followNotifications: followNotifications ?? this.followNotifications,
      messageNotifications: messageNotifications ?? this.messageNotifications,
      privateAccount: privateAccount ?? this.privateAccount,
      allowMessageRequests: allowMessageRequests ?? this.allowMessageRequests,
      showSensitiveComments:
          showSensitiveComments ?? this.showSensitiveComments,
    );
  }
}
