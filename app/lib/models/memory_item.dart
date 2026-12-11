class MemoryCategory {
  static const String preference = 'preference';
  static const String person = 'person';
  static const String routine = 'routine';
  static const String goal = 'goal';
  static const String fact = 'fact';

  static const List<String> all = [
    preference,
    routine,
    person,
    goal,
    fact,
  ];

  static String normalize(String raw) {
    final clean = raw.trim().toLowerCase();
    if (all.contains(clean)) return clean;
    if (clean.startsWith('pref')) return preference;
    if (clean.startsWith('peop') || clean == 'contact' || clean == 'family') {
      return person;
    }
    if (clean.startsWith('rout') || clean == 'habit' || clean == 'schedule') {
      return routine;
    }
    if (clean.startsWith('goal')) return goal;
    return fact;
  }

  static String label(String category) {
    switch (normalize(category)) {
      case preference:
        return 'Preferences';
      case person:
        return 'People';
      case routine:
        return 'Routines';
      case goal:
        return 'Goals';
      default:
        return 'Facts';
    }
  }
}

class MemoryItem {
  final String id;
  final String text;
  final String category;
  final DateTime createdAt;
  final DateTime lastUsedAt;
  final String source; // 'explicit' | 'auto'
  final bool pinned;

  const MemoryItem({
    required this.id,
    required this.text,
    required this.category,
    required this.createdAt,
    required this.lastUsedAt,
    this.source = 'explicit',
    this.pinned = false,
  });

  MemoryItem copyWith({
    String? id,
    String? text,
    String? category,
    DateTime? createdAt,
    DateTime? lastUsedAt,
    String? source,
    bool? pinned,
  }) {
    return MemoryItem(
      id: id ?? this.id,
      text: text ?? this.text,
      category: category ?? this.category,
      createdAt: createdAt ?? this.createdAt,
      lastUsedAt: lastUsedAt ?? this.lastUsedAt,
      source: source ?? this.source,
      pinned: pinned ?? this.pinned,
    );
  }

  factory MemoryItem.fromMap(Map<String, dynamic> map) {
    final rawText = (map['text'] ?? map['value'] ?? '').toString().trim();
    final rawId = (map['id'] ?? map['key'] ?? '').toString().trim();
    final rawCreated =
        (map['created_at'] ?? map['updated_at'] ?? '').toString();
    final rawUsed =
        (map['last_used_at'] ?? map['updated_at'] ?? rawCreated).toString();
    final rawPinned = map['pinned'];
    return MemoryItem(
      id: rawId,
      text: rawText,
      category: MemoryCategory.normalize((map['category'] ?? 'fact').toString()),
      createdAt: DateTime.tryParse(rawCreated) ?? DateTime.now(),
      lastUsedAt: DateTime.tryParse(rawUsed) ?? DateTime.now(),
      source: (map['source'] ?? 'explicit').toString() == 'auto'
          ? 'auto'
          : 'explicit',
      pinned: rawPinned == true || rawPinned == 1,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'key': id,
        'text': text,
        'value': text,
        'category': category,
        'created_at': createdAt.toIso8601String(),
        'last_used_at': lastUsedAt.toIso8601String(),
        'updated_at': lastUsedAt.toIso8601String(),
        'source': source,
        'pinned': pinned ? 1 : 0,
      };
}

class SensitiveMemoryGuard {
  static final List<RegExp> _sensitivePatterns = [
    // Health & medical
    RegExp(
      r'\b(diagnos(is|ed)|prescription|medication|dosage|blood pressure|diabetes|asthma|cancer|therapy|antidepressant|medical condition|cholesterol|allergy to|allergic to|chronic)\b',
      caseSensitive: false,
    ),
    // Financial details
    RegExp(
      r'\b(credit card|debit card|bank account|routing number|account number|cvv|iban|swift code|salary is|make \$|annual income|net worth|tax id|upi id|pin code|atm pin)\b',
      caseSensitive: false,
    ),
    // Passwords, secrets, keys
    RegExp(
      r'\b(password|passcode|api key|secret key|private key|seed phrase|recovery phrase|app password)\b',
      caseSensitive: false,
    ),
    RegExp(r'AIza[0-9A-Za-z_-]{16,}|AQ\.[0-9A-Za-z_-]{20,}|sk_[0-9A-Za-z_-]{16,}|ghp_[0-9A-Za-z]{16,}'),
    // Government IDs & SSN-like formats
    RegExp(
      r'\b(ssn|social security|passport number|aadhaar|pan number|pan card|driver.?s? license|national id)\b',
      caseSensitive: false,
    ),
    RegExp(r'\b\d{3}-\d{2}-\d{4}\b'),
    // Precise street addresses
    RegExp(
      r'\b\d{1,5}\s+[A-Za-z0-9.\s]{2,30}\s+(street|st|avenue|ave|road|rd|boulevard|blvd|lane|ln|drive|dr|court|ct|apt|apartment|flat)\b',
      caseSensitive: false,
    ),
    // Third-party private details
    RegExp(
      r"\b[a-z]+(?:'s|s')\s+(phone number|address|password|salary|ssn|bank|diagnosis|email is)\b",
      caseSensitive: false,
    ),
  ];

  static bool isSensitive(String text) {
    final clean = text.trim();
    if (clean.isEmpty) return false;
    for (final rx in _sensitivePatterns) {
      if (rx.hasMatch(clean)) return true;
    }
    return false;
  }
}
