//
//  JiraBranchName.swift
//  GitHalls
//

import Foundation

/// The word a branch name starts with: "feature", "fix" or "chore".
///
/// A type that says what the work is decides it: a Bug is a fix, a Story a
/// feature. Most cards are a plain Task, though, and a Task can be either, so
/// for those the title decides: "Corrigir…" is a fix, "Refatorar…" a chore,
/// and anything else a feature, which is what most branches are.
///
/// Deliberately not `ConventionalCommitType`. That list spells the type "feat"
/// because the Conventional Commits spec requires it in a commit subject —
/// changing that string to suit a branch name would change every message the
/// app writes. The two vocabularies also differ in size and purpose: eleven
/// entries to help someone word a commit, three words to say what a branch is
/// for.
enum JiraBranchType {
    static let feature = "feature"
    static let fix = "fix"
    static let chore = "chore"

    /// Types that say what the work is. Keys are already folded — `JiraText.fold`
    /// is what looks them up.
    private static let byType: [String: String] = [
        "bug": fix,
        "bugfix": fix,
        "defect": fix,
        "defeito": fix,
        "erro": fix,
        "falha": fix,
        "incident": fix,
        "incidente": fix,
        "problema": fix,
        "hotfix": fix,

        "story": feature,
        "historia": feature,
        "estoria": feature,
        "epic": feature,
        "epico": feature,
        "new feature": feature,
        "feature": feature,
        "funcionalidade": feature,
        "nova funcionalidade": feature,
        "improvement": feature,
        "enhancement": feature,
        "melhoria": feature,

        "chore": chore,
        "manutencao": chore
    ]

    /// Types that say nothing about the work: the title has to.
    private static let genericTypes: Set<String> = [
        "task", "tarefa", "sub-task", "subtask", "subtarefa", "sub-tarefa"
    ]

    /// Title words that make a generic card a fix. Prefixes, so that
    /// "corrigir", "corrige" and "correção" all count.
    private static let fixPrefixes = [
        "corrig", "correc", "consert", "bug", "erro", "falha", "hotfix",
        "defeito", "crash", "problema", "quebr", "trava"
    ]

    /// Whole words only: "fixar" (to pin) is not a fix.
    private static let fixWords: Set<String> = ["fix", "fixes", "fixed"]

    private static let chorePrefixes = [
        "chore", "refator", "refactor", "dependenc", "upgrade", "bump", "limpeza", "cleanup",
        "manutenc"
    ]

    private static let wordSeparators = CharacterSet(charactersIn: " -_/\\.,:;()[]")

    static func of(_ issue: JiraIssue) -> String { of(issue.type, summary: issue.summary) }

    static func of(_ jiraType: String?, summary: String? = nil) -> String {
        let folded = JiraText.fold(jiraType)

        if let exact = byType[folded] { return exact }

        // A project is free to invent "Bug de Produção" or "Story - Frontend",
        // so the words are tried one at a time. By word and not by substring:
        // "Debug tooling" contains "bug" and is not a bug.
        if !genericTypes.contains(folded) {
            for word in words(folded) {
                if let byWord = byType[word] { return byWord }
            }
        }

        return fromTitle(summary)
    }

    /// A fix wins over a chore: "Corrigir dependência quebrada" is a fix.
    static func fromTitle(_ summary: String?) -> String {
        let titleWords = words(JiraText.fold(summary))
        func mentions(_ prefixes: [String]) -> Bool {
            titleWords.contains { word in prefixes.contains { word.hasPrefix($0) } }
        }
        if mentions(fixPrefixes) || titleWords.contains(where: fixWords.contains) { return fix }
        if mentions(chorePrefixes) { return chore }
        return feature
    }

    private static func words(_ folded: String) -> [String] {
        folded.components(separatedBy: wordSeparators).filter { !$0.isEmpty }
    }
}

/// The branch name an issue suggests: "feature-SWEB-12903" — what the branch is
/// for, then the card it belongs to.
///
/// The summary is deliberately not part of it. A branch is looked up by its
/// card, and the key is what people say out loud; a slug of the title only made
/// the name longer and turned every rename of the card into a name that no
/// longer matched. A suggestion, not a rule — the user edits it before anything
/// is created.
enum JiraBranchName {
    static func suggest(for issue: JiraIssue) -> String {
        suggest(key: issue.key, jiraType: issue.type, summary: issue.summary)
    }

    static func suggest(key: String, jiraType: String?, summary: String? = nil) -> String {
        let type = JiraBranchType.of(jiraType, summary: summary)
        let sanitized = sanitize(key)

        return sanitized.isEmpty ? type : "\(type)-\(sanitized)"
    }

    /// Keeps the key exactly as Jira spells it, upper case included, and
    /// collapses anything git would refuse into a single dash.
    private static func sanitize(_ key: String) -> String {
        var result = ""

        for character in key.trimmingCharacters(in: .whitespaces) {
            if (character.isASCII && (character.isLetter || character.isNumber))
                || character == "_" || character == "-" {
                result.append(character)
            } else if let last = result.last, last != "-" {
                result.append("-")
            }
        }

        return result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}
