/// `{案1|案2|案3|案4}` 形式のブレース構文を解析し、
/// 送信対象ペインへバリエーションプロンプトを割り当てるユーティリティ。
///
/// 選択肢グループは単一階層として扱います（ネストした `{b|c}` は外側に `|` がない場合のみ
/// 内側がグループとして認識されます）。
class PromptVariationUtils {
  const PromptVariationUtils._();

  static const int defaultMaxCombinations = 64;
  static const int maxAllowedCombinations = 256;

  static int _clampMaxCombinations(int value) {
    if (value < 1) return 1;
    if (value > maxAllowedCombinations) return maxAllowedCombinations;
    return value;
  }

  static bool containsVariationSyntax(String template) {
    final trimmed = template.trim();
    if (trimmed.isEmpty) return false;
    final tokens = _tokenizeTemplate(template);
    if (!tokens.any((t) => t.choices.toSet().length > 1)) {
      return false;
    }
    final deduped = _dedupeTokenChoices(tokens);
    return _hasAtLeastTwoDistinctExpansions(deduped);
  }

  static List<_PromptToken> _dedupeTokenChoices(List<_PromptToken> tokens) {
    final isSingleToken = tokens.length == 1;
    return [
      for (final token in tokens)
        _PromptToken(
          _dedupeChoices(token.choices, trimAndDropEmpty: isSingleToken),
        ),
    ];
  }

  static List<String> _dedupeChoices(
    List<String> choices, {
    required bool trimAndDropEmpty,
  }) {
    final seen = <String>{};
    final result = <String>[];
    for (final raw in choices) {
      final candidate = trimAndDropEmpty ? raw.trim() : raw;
      if (trimAndDropEmpty && candidate.isEmpty) continue;
      if (seen.add(candidate)) {
        result.add(candidate);
      }
    }
    return result;
  }

  static bool _hasAtLeastTwoDistinctExpansions(List<_PromptToken> tokens) {
    if (tokens.isEmpty) return false;
    // Track index tuples instead of repeatedly concatenating large prefix strings.
    var prefixes = <List<int>>[const <int>[]];

    for (var tokenIndex = 0; tokenIndex < tokens.length; tokenIndex++) {
      final isLastToken = tokenIndex == tokens.length - 1;
      final choices = tokens[tokenIndex].choices;
      if (choices.isEmpty) return false;
      if (isLastToken) {
        final distinct = <String>{};
        for (final prefix in prefixes) {
          for (var c = 0; c < choices.length; c++) {
            final candidate = _materializeCandidate(tokens, prefix, choices[c]);
            if (candidate.isEmpty) continue;
            distinct.add(candidate);
            if (distinct.length >= 2) return true;
          }
        }
        return false;
      }
      final next = <List<int>>[];
      final nextKeys = <String>{};
      for (final prefix in prefixes) {
        for (var c = 0; c < choices.length; c++) {
          final key = prefix.isEmpty ? '$c' : '${prefix.join(",")},$c';
          if (!nextKeys.add(key)) continue;
          next.add([...prefix, c]);
          // Keep bounded even on degenerate multi-group templates; distinct
          // final outputs are still checked before exhausting combinations.
          if (next.length >= defaultMaxCombinations) break;
        }
        if (next.length >= defaultMaxCombinations) break;
      }
      prefixes = next;
    }
    return false;
  }

  static String _materializeCandidate(
    List<_PromptToken> tokens,
    List<int> prefixIndices,
    String lastChoice,
  ) {
    final buffer = StringBuffer();
    for (var i = 0; i < prefixIndices.length; i++) {
      buffer.write(tokens[i].choices[prefixIndices[i]]);
    }
    buffer.write(lastChoice);
    return buffer.toString().trim();
  }

  /// テンプレート内で有効な選択肢グループ（`{a|b}` 等）の出現回数を返す。
  /// [expand] / [containsVariationSyntax] と同一のブレース・エスケープ規則を使用する。
  static Map<String, int> extractChoiceGroupCounts(String input) {
    final groupEnds = _findValidChoiceGroupEnds(input);
    final counts = <String, int>{};
    var i = 0;
    while (i < input.length) {
      final ch = input.codeUnitAt(i);
      if (ch == 0x5C && i + 1 < input.length) {
        final next = input.codeUnitAt(i + 1);
        if (next == 0x7B || next == 0x7D || next == 0x7C || next == 0x5C) {
          i += 2;
          continue;
        }
      }
      if (ch == 0x7B) {
        final endIdx = groupEnds[i];
        if (endIdx != null) {
          final group = input.substring(i, endIdx + 1);
          counts[group] = (counts[group] ?? 0) + 1;
          i = endIdx + 1;
          continue;
        }
      }
      i++;
    }
    return counts;
  }

  /// ブレース構文 `{a|b|c}` を展開し、バリエーション文字列のリストを返す。
  /// バリエーション構文がない場合は `[template.trim()]`（空文字時は空リスト）を返す。
  static List<String> expand(
    String template, {
    int maxCombinations = defaultMaxCombinations,
  }) {
    final trimmed = template.trim();
    if (trimmed.isEmpty) return const [];

    final tokens = _tokenizeTemplate(template);
    return _expandTokens(tokens, trimmed, maxCombinations: maxCombinations);
  }

  static List<String> _expandTokens(
    List<_PromptToken> tokens,
    String trimmedFallback, {
    required int maxCombinations,
  }) {
    final dedupedTokens = _dedupeTokenChoices(tokens);
    if (!dedupedTokens.any((t) => t.choices.length > 1)) {
      if (dedupedTokens.isEmpty ||
          dedupedTokens.any((t) => t.choices.isEmpty)) {
        return [trimmedFallback];
      }
      final literal = dedupedTokens.map((t) => t.choices.first).join().trim();
      return [literal.isEmpty ? trimmedFallback : literal];
    }

    final safeCap = _clampMaxCombinations(maxCombinations);
    var prefixes = <List<int>>[const <int>[]];

    for (var tokenIndex = 0; tokenIndex < dedupedTokens.length; tokenIndex++) {
      final isLastToken = tokenIndex == dedupedTokens.length - 1;
      final choices = dedupedTokens[tokenIndex].choices;
      if (choices.isEmpty) return [trimmedFallback];
      if (isLastToken) {
        final seenOutputs = <String>{};
        final results = <String>[];
        for (final prefix in prefixes) {
          for (var c = 0; c < choices.length; c++) {
            final normalized = _materializeCandidate(
              dedupedTokens,
              prefix,
              choices[c],
            );
            if (normalized.isEmpty || !seenOutputs.add(normalized)) continue;
            results.add(normalized);
            if (results.length >= safeCap) break;
          }
          if (results.length >= safeCap) break;
        }
        return results.isEmpty ? [trimmedFallback] : results;
      }

      final next = <List<int>>[];
      for (final prefix in prefixes) {
        for (var c = 0; c < choices.length; c++) {
          next.add([...prefix, c]);
          if (next.length >= safeCap) break;
        }
        if (next.length >= safeCap) break;
      }
      prefixes = next;
    }

    return [trimmedFallback];
  }

  /// 選択済みターゲットペイン [targets] の順でプロンプトを割り当てる。
  /// 候補数がペイン数より少ない場合はラウンドロビンで割り当てる。
  static Map<int, String> assignPromptsToPanes({
    required String template,
    required List<int> targets,
    required bool enabled,
    int maxCombinations = defaultMaxCombinations,
    int startOffset = 0,
  }) {
    if (targets.isEmpty) return const {};
    final basePrompt = template.trim();
    if (!enabled) {
      return {for (final pane in targets) pane: basePrompt};
    }
    final expanded = expand(template, maxCombinations: maxCombinations);
    if (expanded.isEmpty) {
      return {for (final pane in targets) pane: basePrompt};
    }
    final safeOffset = startOffset < 0 ? 0 : startOffset;
    final len = expanded.length;
    final result = <int, String>{};
    for (var i = 0; i < targets.length; i++) {
      final index = ((safeOffset % len) + (i % len)) % len;
      result[targets[i]] = expanded[index];
    }
    return result;
  }

  static bool hasDistinctPanePrompts(Map<int, String> assignments) {
    if (assignments.length <= 1) return false;
    return assignments.values.toSet().length > 1;
  }

  /// Precomputes closing `}` indices for every `{` that has at least one `|`
  /// at the same brace depth, guaranteeing strictly O(n) tokenization even on
  /// inputs such as `'{' * 50000` or `'{a' * 20000 + '}'`.
  static Map<int, int> _findValidChoiceGroupEnds(String input) {
    final openStack = <int>[];
    final hasPipeAtDepth = <bool>[];
    final groupEnds = <int, int>{};

    var i = 0;
    while (i < input.length) {
      final ch = input.codeUnitAt(i);
      if (ch == 0x5C && i + 1 < input.length) {
        final next = input.codeUnitAt(i + 1);
        if (next == 0x7B || next == 0x7D || next == 0x7C || next == 0x5C) {
          i += 2;
          continue;
        }
      }
      if (ch == 0x7B) {
        openStack.add(i);
        hasPipeAtDepth.add(false);
      } else if (ch == 0x7C) {
        if (hasPipeAtDepth.isNotEmpty) {
          hasPipeAtDepth[hasPipeAtDepth.length - 1] = true;
        }
      } else if (ch == 0x7D) {
        if (openStack.isNotEmpty) {
          final openIdx = openStack.removeLast();
          final sawPipe = hasPipeAtDepth.removeLast();
          if (sawPipe) {
            groupEnds[openIdx] = i;
          }
        }
      }
      i++;
    }
    return groupEnds;
  }

  static List<_PromptToken> _tokenizeTemplate(String input) {
    final groupEnds = _findValidChoiceGroupEnds(input);
    final tokens = <_PromptToken>[];
    final literal = StringBuffer();
    var i = 0;

    void flushLiteral() {
      if (literal.isEmpty) return;
      tokens.add(_PromptToken([literal.toString()]));
      literal.clear();
    }

    while (i < input.length) {
      final ch = input[i];
      if (ch == r'\' && i + 1 < input.length) {
        final next = input[i + 1];
        if (next == '{' || next == '}' || next == '|' || next == r'\') {
          literal.write(next);
          i += 2;
          continue;
        }
      }

      if (ch == '{') {
        final endIdx = groupEnds[i];
        if (endIdx != null) {
          flushLiteral();
          tokens.add(_PromptToken(_readChoiceGroup(input, i + 1, endIdx)));
          i = endIdx + 1;
          continue;
        }
      }

      literal.write(ch);
      i++;
    }
    flushLiteral();
    return tokens;
  }

  static List<String> _readChoiceGroup(
    String input,
    int contentStart,
    int endIndex,
  ) {
    final choices = <String>[];
    final current = StringBuffer();
    var depth = 0;
    var i = contentStart;

    while (i < endIndex) {
      final ch = input[i];
      if (ch == r'\' && i + 1 < endIndex) {
        final next = input[i + 1];
        if (next == '{' || next == '}' || next == '|' || next == r'\') {
          current.write(next);
          i += 2;
          continue;
        }
      }
      if (ch == '{') {
        depth++;
        current.write(ch);
      } else if (ch == '}') {
        depth--;
        current.write(ch);
      } else if (ch == '|' && depth == 0) {
        choices.add(current.toString());
        current.clear();
      } else {
        current.write(ch);
      }
      i++;
    }
    choices.add(current.toString());
    return choices;
  }
}

class _PromptToken {
  const _PromptToken(this.choices);
  final List<String> choices;
}
