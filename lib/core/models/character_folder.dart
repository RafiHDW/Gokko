/// A user-created folder for organizing local characters.
///
/// Membership is stored separately (`character_folder_members`); a character
/// may belong to many folders, but never twice to the same folder.
class CharacterFolder {
  final String id;
  final String name;
  final String? color;
  final int sortOrder;
  final int createdAt;
  final int updatedAt;

  const CharacterFolder({
    required this.id,
    required this.name,
    this.color,
    this.sortOrder = 0,
    this.createdAt = 0,
    this.updatedAt = 0,
  });
}
