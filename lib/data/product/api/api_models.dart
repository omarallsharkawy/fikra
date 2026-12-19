import '../models.dart';

Map<String, dynamic> object(dynamic value) => value as Map<String, dynamic>;
DateTime date(dynamic value) => DateTime.parse(value as String);
List<String> strings(dynamic value) =>
    value == null ? const [] : List<String>.unmodifiable([for (final item in value as List) item as String]);

Account accountFromJson(dynamic value) => Account.fromJson(object(value));
TokenPair tokensFromJson(dynamic value, DateTime now) => TokenPair.fromJson(object(value), now: now);
KnowledgeProject projectFromJson(dynamic value) => KnowledgeProject.fromJson(object(value));
KnowledgeNote noteFromJson(dynamic value) => KnowledgeNote.fromJson(object(value));
NoteSourceReference sourceFromJson(dynamic value) => NoteSourceReference.fromJson(object(value));
Conversation conversationFromJson(dynamic value) => Conversation.fromJson(object(value));
KnowledgeMessage messageFromJson(dynamic value) => KnowledgeMessage.fromJson(object(value));
KnowledgeGraph graphFromJson(dynamic value) => KnowledgeGraph.fromJson(object(value));
