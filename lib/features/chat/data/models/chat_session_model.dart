class ChatSessionModel {
  final String id;
  final String partnerId;
  final String? partnerName;
  final String? partnerAvatar;
  final String? partnerRole;
  final String? lastMessage;
  final String updatedAt;
  final int unreadCount;
  final bool isOnline;
  final bool isTyping;
  final String? lastSeen;
  final bool isAdmin;

  const ChatSessionModel({
    required this.id,
    required this.partnerId,
    this.partnerName,
    this.partnerAvatar,
    this.partnerRole,
    this.lastMessage,
    required this.updatedAt,
    this.unreadCount = 0,
    this.isOnline = false,
    this.isTyping = false,
    this.lastSeen,
    this.isAdmin = false,
  });

  factory ChatSessionModel.fromJson(Map<String, dynamic> json) {
    return ChatSessionModel(
      id: (json['id'] ?? '').toString().trim(),
      partnerId: (json['partnerId'] ?? json['partner_id'] ?? '')
          .toString()
          .trim(),
      partnerName: _cleanString(json['partnerName'] ?? json['partner_name']),
      partnerAvatar: _cleanString(
        json['partnerAvatar'] ??
            json['partner_avatar'] ??
            json['partnerImage'] ??
            json['partner_image'],
      ),
      partnerRole: _cleanString(json['partnerRole'] ?? json['partner_role']),
      lastMessage: _cleanString(json['lastMessage'] ?? json['last_message']),
      updatedAt:
          _cleanString(json['updatedAt'] ?? json['updated_at']) ??
          DateTime.now().toUtc().toIso8601String(),
      unreadCount: _parseInt(json['unreadCount'] ?? json['unread_count']),
      isOnline: _parseBool(json['isOnline'] ?? json['is_online']),
      isTyping: _parseBool(json['isTyping'] ?? json['is_typing']),
      lastSeen: _cleanString(json['lastSeen'] ?? json['last_seen']),
      isAdmin: _parseBool(json['isAdmin'] ?? json['is_admin']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'partnerId': partnerId,
      'partnerName': partnerName,
      'partnerAvatar': partnerAvatar,
      'partnerRole': partnerRole,
      'lastMessage': lastMessage,
      'updatedAt': updatedAt,
      'unreadCount': unreadCount,
      'isOnline': isOnline,
      'isTyping': isTyping,
      'lastSeen': lastSeen,
      'isAdmin': isAdmin,
    };
  }

  ChatSessionModel copyWith({
    String? id,
    String? partnerId,
    String? partnerName,
    String? partnerAvatar,
    String? partnerRole,
    String? lastMessage,
    String? updatedAt,
    int? unreadCount,
    bool? isOnline,
    bool? isTyping,
    String? lastSeen,
    bool clearLastSeen = false,
    bool? isAdmin,
  }) {
    return ChatSessionModel(
      id: id ?? this.id,
      partnerId: partnerId ?? this.partnerId,
      partnerName: partnerName ?? this.partnerName,
      partnerAvatar: partnerAvatar ?? this.partnerAvatar,
      partnerRole: partnerRole ?? this.partnerRole,
      lastMessage: lastMessage ?? this.lastMessage,
      updatedAt: updatedAt ?? this.updatedAt,
      unreadCount: unreadCount ?? this.unreadCount,
      isOnline: isOnline ?? this.isOnline,
      isTyping: isTyping ?? this.isTyping,
      lastSeen: clearLastSeen ? null : (lastSeen ?? this.lastSeen),
      isAdmin: isAdmin ?? this.isAdmin,
    );
  }

  static String? _cleanString(dynamic value) {
    if (value == null) return null;
    final trimmed = value.toString().trim();
    if (trimmed.isEmpty || trimmed.toLowerCase() == 'null') return null;
    return trimmed;
  }

  static int _parseInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim()) ?? 0;
    return 0;
  }

  static bool _parseBool(dynamic value) {
    if (value is bool) return value;
    if (value is int) return value == 1;
    if (value is String) {
      final lower = value.trim().toLowerCase();
      return lower == 'true' || lower == '1';
    }
    return false;
  }
}
