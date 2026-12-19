/// Backend-owned values. These are separate from the legacy local database.
List<String> _jsonStrings(dynamic value) =>
    value == null ? const [] : List<String>.unmodifiable([for (final item in value as List) item as String]);

class Account {
  const Account({required this.id, required this.email, required this.emailVerified, this.name});

  factory Account.fromJson(Map<String, dynamic> json) => Account(
    id: json['id'] as String,
    email: json['email'] as String,
    emailVerified: json['email_verified'] as bool,
    name: json['name'] as String?,
  );

  final String id;
  final String email;
  final bool emailVerified;
  final String? name;
}

class TokenPair {
  const TokenPair({required this.access, required this.refresh, required this.expiresAt});

  factory TokenPair.fromJson(Map<String, dynamic> json, {DateTime? now}) => TokenPair(
    access: json['access_token'] as String,
    refresh: json['refresh_token'] as String,
    expiresAt: (now ?? DateTime.now()).add(Duration(seconds: (json['expires_in'] as num? ?? 900).toInt())),
  );

  final String access;
  final String refresh;
  final DateTime expiresAt;
}

class SessionGrant {
  const SessionGrant(this.account, {this.tokens});
  final Account account;

  /// Development sessions have no real credentials.
  final TokenPair? tokens;
}

class KnowledgeProject {
  const KnowledgeProject({required this.id, required this.name, required this.isGeneral, required this.createdAt});

  factory KnowledgeProject.fromJson(Map<String, dynamic> json) => KnowledgeProject(
    id: json['id'] as String,
    name: json['name'] as String,
    isGeneral: json['is_general'] as bool,
    createdAt: DateTime.parse(json['created_at'] as String),
  );

  final String id;
  final String name;
  final bool isGeneral;
  final DateTime createdAt;
}

enum ProcessingState {
  queued,
  processing,
  completed,
  failed,
  unknown;

  static ProcessingState parse(String value) => values.firstWhere((s) => s.name == value, orElse: () => unknown);
  bool get pending => this == queued || this == processing;
}

class KnowledgeNote {
  const KnowledgeNote({
    required this.id,
    required this.projectId,
    required this.title,
    required this.content,
    required this.concepts,
    required this.proposal,
    required this.revision,
    required this.generation,
    required this.processing,
    required this.createdAt,
    required this.updatedAt,
    this.isFavorite = false,
  });

  factory KnowledgeNote.fromJson(Map<String, dynamic> json) => KnowledgeNote(
    id: json['id'] as String,
    projectId: json['project_id'] as String,
    title: json['title'] as String?,
    content: json['content'] as String,
    concepts: _jsonStrings(json['concepts']),
    proposal: json['refinement_proposal'] as String?,
    revision: (json['revision'] as num).toInt(),
    generation: (json['processing_generation'] as num).toInt(),
    processing: ProcessingState.parse(json['processing_status'] as String),
    createdAt: DateTime.parse(json['created_at'] as String),
    updatedAt: DateTime.parse(json['updated_at'] as String),
    isFavorite: json['is_favorite'] as bool? ?? false,
  );

  final bool isFavorite;
  final String id, projectId, content;
  final String? title, proposal;
  final List<String> concepts;
  final int revision, generation;
  final ProcessingState processing;
  final DateTime createdAt, updatedAt;

  KnowledgeNote copyWith({
    String? content,
    String? title,
    bool clearTitle = false,
    List<String>? concepts,
    String? proposal,
    bool clearProposal = false,
    int? revision,
    int? generation,
    ProcessingState? processing,
    DateTime? updatedAt,
    bool? isFavorite,
  }) => KnowledgeNote(
    id: id,
    projectId: projectId,
    title: clearTitle ? null : title ?? this.title,
    content: content ?? this.content,
    concepts: List.unmodifiable(concepts ?? this.concepts),
    proposal: clearProposal ? null : proposal ?? this.proposal,
    revision: revision ?? this.revision,
    generation: generation ?? this.generation,
    processing: processing ?? this.processing,
    createdAt: createdAt,
    isFavorite: isFavorite ?? this.isFavorite,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

/// Presence is independent of the value: omitted title differs from null title.
class NotePatch {
  const NotePatch({this.content, this.title, this.includesTitle = false});
  final String? content, title;
  final bool includesTitle;
  Map<String, Object?> get fields => {if (content != null) 'content': content, if (includesTitle) 'title': title};
}

class CreateAttempt {
  const CreateAttempt({
    required this.accountId,
    required this.projectId,
    required this.key,
    required this.content,
    this.title,
  });
  final String accountId, projectId, key, content;
  final String? title;
  bool samePayload(CreateAttempt other) =>
      accountId == other.accountId && projectId == other.projectId && content == other.content && title == other.title;
}

enum RefinementAction { accept, reject, regenerate }

class NoteSourceReference {
  const NoteSourceReference(this.noteId, this.title);

  factory NoteSourceReference.fromJson(Map<String, dynamic> json) =>
      NoteSourceReference(json['note_id'] as String, json['title'] as String?);

  final String noteId;
  final String? title;
}

class GraphRelationship {
  const GraphRelationship(this.source, this.target, this.sharedConcepts);

  factory GraphRelationship.fromJson(Map<String, dynamic> json) => GraphRelationship(
    json['source_note_id'] as String,
    json['target_note_id'] as String,
    _jsonStrings(json['shared_concepts']),
  );

  final String source, target;
  final List<String> sharedConcepts;
}

class KnowledgeGraphNode {
  const KnowledgeGraphNode({required this.id, required this.title, required this.concepts, required this.updatedAt});

  factory KnowledgeGraphNode.fromJson(Map<String, dynamic> json) => KnowledgeGraphNode(
    id: json['id'] as String,
    title: json['title'] as String?,
    concepts: _jsonStrings(json['concepts']),
    updatedAt: DateTime.parse(json['updated_at'] as String),
  );

  final String id;
  final String? title;
  final List<String> concepts;
  final DateTime updatedAt;
}

class KnowledgeGraph {
  const KnowledgeGraph({this.nodes = const [], this.edges = const []});

  factory KnowledgeGraph.fromJson(Map<String, dynamic> json) => KnowledgeGraph(
    nodes: [for (final v in json['nodes'] as List) KnowledgeGraphNode.fromJson(v as Map<String, dynamic>)],
    edges: [for (final v in json['edges'] as List) GraphRelationship.fromJson(v as Map<String, dynamic>)],
  );

  final List<KnowledgeGraphNode> nodes;
  final List<GraphRelationship> edges;
}

class NoteSearchResult {
  const NoteSearchResult({required this.noteId, required this.title, required this.content, required this.score});

  factory NoteSearchResult.fromJson(Map<String, dynamic> json) => NoteSearchResult(
    noteId: json['note_id'] as String,
    title: json['title'] as String?,
    content: json['content'] as String,
    score: (json['score'] as num).toDouble(),
  );

  final String noteId, content;
  final String? title;
  final double score;
}

class Conversation {
  const Conversation({
    required this.id,
    required this.projectId,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Conversation.fromJson(Map<String, dynamic> json) => Conversation(
    id: json['id'] as String,
    projectId: json['project_id'] as String,
    title: json['title'] as String?,
    createdAt: DateTime.parse(json['created_at'] as String),
    updatedAt: DateTime.parse(json['updated_at'] as String),
  );

  final String id, projectId;
  final String? title;
  final DateTime createdAt, updatedAt;
}

class KnowledgeMessage {
  const KnowledgeMessage({
    required this.id,
    required this.role,
    required this.content,
    required this.supported,
    required this.createdAt,
    this.sources = const [],
  });

  factory KnowledgeMessage.fromJson(Map<String, dynamic> json) {
    final rawSources = json['sources'];
    return KnowledgeMessage(
      id: json['id'] as String,
      role: json['role'] as String,
      content: json['content'] as String,
      supported: json['supported'] as bool?,
      createdAt: DateTime.parse(json['created_at'] as String),
      sources: rawSources == null
          ? const []
          : List<NoteSourceReference>.unmodifiable([
              for (final s in rawSources as List) NoteSourceReference.fromJson(s as Map<String, dynamic>),
            ]),
    );
  }

  final String id, role, content;
  final bool? supported;
  final DateTime createdAt;
  final List<NoteSourceReference> sources;
}

class ConversationHistory {
  const ConversationHistory(this.conversation, this.messages);

  factory ConversationHistory.fromJson(Map<String, dynamic> json) => ConversationHistory(
    Conversation.fromJson(json),
    [for (final m in json['messages'] as List) KnowledgeMessage.fromJson(m as Map<String, dynamic>)],
  );

  final Conversation conversation;
  final List<KnowledgeMessage> messages;
}

sealed class ChatEvent {
  const ChatEvent();
}

class ChatDelta extends ChatEvent {
  const ChatDelta(this.content);
  final String content;
}

class ChatComplete extends ChatEvent {
  const ChatComplete(this.conversation, this.user, this.assistant);
  final Conversation conversation;
  final KnowledgeMessage user, assistant;
}

class ChatError extends ChatEvent {
  const ChatError(this.failure);
  final ProductFailure failure;
}

enum FailureKind {
  validation,
  unauthorized,
  unverified,
  forbidden,
  notFound,
  conflict,
  gone,
  tooLarge,
  mediaType,
  quota,
  unavailable,
  uncertain,
}

enum FailureCause { connection, timeout, secureConnection, invalidResponse }

class ProductFailure implements Exception {
  const ProductFailure(this.kind, {this.retryAfter, this.field, this.cause, this.status});
  final FailureKind kind;
  final Duration? retryAfter;
  final String? field;
  final FailureCause? cause;
  final int? status;
  static ProductFailure from(Object error) =>
      error is ProductFailure ? error : const ProductFailure(FailureKind.uncertain);
  // No private request or exception payload is exposed to logging/UI.
  @override
  String toString() => 'ProductFailure(${kind.name})';
}

class RecordedClip {
  const RecordedClip(this.path, this.mimeType, this.duration);
  final String path, mimeType;
  final Duration duration;
}
