/// Relationship between the signed-in user and another user.
enum FriendRelationStatus {
  /// No pending request and no friendship.
  none,

  /// Current user sent a pending request.
  outgoingPending,

  /// Other user sent a pending request to the current user.
  incomingPending,

  /// Accepted friendship exists.
  friends,

  /// A block exists between the two users (requests not allowed).
  blocked,
}
