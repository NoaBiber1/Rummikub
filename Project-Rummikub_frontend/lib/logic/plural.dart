/// "1 tile", "3 tiles": [count] with [noun] in the right number. [plural]
/// is for nouns that do not just take an "s".
String countOf(int count, String noun, {String? plural}) =>
    '$count ${count == 1 ? noun : plural ?? '${noun}s'}';
