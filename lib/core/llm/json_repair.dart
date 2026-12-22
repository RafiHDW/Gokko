/// Extracts the first complete JSON array from an LLM response that may be
/// wrapped in a markdown code fence or surrounding prose.
///
/// Unlike a first/last-bracket slice, the scan balances nested arrays and
/// objects and ignores brackets inside quoted strings, including escaped
/// quotes. The returned text is not validated as JSON: common defects such as
/// comments and trailing commas are intentionally left for [repairJson].
/// Returns `null` when no complete, structurally balanced array is present.
String? extractJsonArray(String text) {
  final start = text.indexOf('[');
  if (start < 0) return null;
  return _extractBalancedJsonRoot(text, start);
}

String? _extractBalancedJsonRoot(String text, int start) {
  final delimiters = <String>[];
  var inString = false;
  var escaped = false;

  for (var i = start; i < text.length; i++) {
    final ch = text[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch == r'\') {
        escaped = true;
      } else if (ch == '"') {
        inString = false;
      }
      continue;
    }
    if (ch == '"') {
      inString = true;
      continue;
    }
    if (ch == '[' || ch == '{') {
      delimiters.add(ch);
      continue;
    }
    if (ch != ']' && ch != '}') continue;
    if (delimiters.isEmpty) return null;
    final opening = delimiters.removeLast();
    if ((opening == '[' && ch != ']') || (opening == '{' && ch != '}')) {
      return null;
    }
    if (delimiters.isEmpty) return text.substring(start, i + 1);
  }
  return null;
}

String repairJson(String input) {
  if (input.isEmpty) return input;
  final buf = StringBuffer();
  var i = 0;
  var inString = false;
  var escaped = false;
  while (i < input.length) {
    final ch = input[i];
    if (inString) {
      buf.write(ch);
      if (escaped) {
        escaped = false;
      } else if (ch == r'\') {
        escaped = true;
      } else if (ch == '"') {
        inString = false;
      }
      i++;
      continue;
    }
    // Outside a string.
    if (ch == '"') {
      inString = true;
      buf.write(ch);
      i++;
      continue;
    }
    // Line comment `// ...` up to end-of-line.
    if (ch == '/' && i + 1 < input.length && input[i + 1] == '/') {
      i += 2;
      while (i < input.length && input[i] != '\n' && input[i] != '\r') {
        i++;
      }
      continue;
    }
    // Block comment `/* ... */`.
    if (ch == '/' && i + 1 < input.length && input[i + 1] == '*') {
      i += 2;
      while (i + 1 < input.length &&
          !(input[i] == '*' && input[i + 1] == '/')) {
        i++;
      }
      i += 2; // consume `*/`
      continue;
    }
    // Ellipsis `...` (LLM "more items here" placeholder).
    if (ch == '.' &&
        i + 2 < input.length &&
        input[i + 1] == '.' &&
        input[i + 2] == '.') {
      i += 3;
      continue;
    }
    // Trailing comma: a `,` whose next non-whitespace char (outside any
    // string) is `]` or `}`. Done inside the scanner — NOT as a post-hoc
    // regex — so a literal `, ]` / `, }` INSIDE a JSON string value (e.g.
    // {"rule": "avoid lists like [a, b, ]"}) is never touched. We only
    // reach here when `inString` is false. Peek ahead over whitespace; if
    // the comma is trailing, drop it (skip the `,`, keep the whitespace so
    // line/column shapes stay close to the original).
    if (ch == ',') {
      var j = i + 1;
      while (j < input.length &&
          (input[j] == ' ' ||
              input[j] == '\t' ||
              input[j] == '\n' ||
              input[j] == '\r')) {
        j++;
      }
      if (j < input.length && (input[j] == ']' || input[j] == '}')) {
        // Skip the comma only; the whitespace run is re-emitted by the
        // normal path on the next iterations.
        i++;
        continue;
      }
    }
    buf.write(ch);
    i++;
  }
  return buf.toString();
}
