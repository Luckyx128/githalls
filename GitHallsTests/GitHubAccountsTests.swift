//
//  GitHubAccountsTests.swift
//  GitHallsTests
//

import Testing
@testable import GitHalls

struct GitHubAccountsTests {
    private let json = """
    {"hosts":{"github.com":[{"state":"success","active":true,"host":"github.com","login":"Luckyx128","tokenSource":"keyring"},\
    {"state":"success","active":false,"host":"github.com","login":"lucasAmbiensys","tokenSource":"keyring"}]}}
    """

    private let text = """
    github.com
      ✓ Logged in to github.com account Luckyx128 (keyring)
      - Active account: true
      - Git operations protocol: https
      - Token: gho_************************************

      ✓ Logged in to github.com account lucasAmbiensys (keyring)
      - Active account: false
    """

    @Test func readsLoginsFromJSON() {
        #expect(GitHubAccounts.logins(fromStatusOutput: json) == ["Luckyx128", "lucasAmbiensys"])
    }

    @Test func readsLoginsFromText() {
        #expect(GitHubAccounts.logins(fromStatusOutput: text) == ["Luckyx128", "lucasAmbiensys"])
    }

    @Test func ignoresBrokenLoginsInJSON() {
        let broken = #"{"hosts":{"github.com":[{"state":"error","login":"old"},{"state":"success","login":"ok"}]}}"#
        #expect(GitHubAccounts.logins(fromStatusOutput: broken) == ["ok"])
    }

    @Test func keepsAccountsWhenGitHubIsUnreachable() {
        let offline = #"{"hosts":{"github.com":[{"state":"error","error":"Get \"https://api.github.com/\": dial tcp: connection refused","login":"a"},{"state":"timeout","login":"b"}]}}"#
        #expect(GitHubAccounts.logins(fromStatusOutput: offline) == ["a", "b"])
    }

    @Test func dropsAccountsWhoseTokenGitHubRefused() {
        let refused = #"{"hosts":{"github.com":[{"state":"error","error":"HTTP 401: Bad credentials (https://api.github.com/)","login":"a"}]}}"#
        #expect(GitHubAccounts.logins(fromStatusOutput: refused).isEmpty)
    }

    @Test func spellsUsernameLikeTheLogin() {
        #expect(GitHubAccounts.canonicalLogin(for: "luckyx128", in: ["other", "Luckyx128"]) == "Luckyx128")
        #expect(GitHubAccounts.canonicalLogin(for: "someone", in: ["Luckyx128"]) == "someone")
    }

    @Test func findsHomebrewFromABarePath() {
        #expect(GitHubAccounts.searchPath(extending: "/usr/bin:/bin", home: "/Users/me")
            == "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin:/Users/me/.local/bin")
        #expect(GitHubAccounts.searchPath(extending: "/opt/homebrew/bin:/usr/bin", home: "/Users/me")
            == "/opt/homebrew/bin:/usr/bin:/usr/local/bin:/Users/me/.local/bin")
    }

    @Test func emptyWhenNotLoggedIn() {
        #expect(GitHubAccounts.logins(fromStatusOutput: "You are not logged into any GitHub hosts.").isEmpty)
    }

    @Test func recognisesAccessErrors() {
        #expect(GitHubAccounts.isAccessError("GraphQL: Could not resolve to a Repository with the name 'A/b'. (repository)"))
        #expect(GitHubAccounts.isAccessError("gh: Not Found (HTTP 404)"))
        #expect(GitHubAccounts.isAccessError("Resource not accessible by personal access token"))
    }

    @Test func otherFailuresAreNotAccessErrors() {
        #expect(!GitHubAccounts.isAccessError("a pull request for branch \"x\" already exists"))
        #expect(!GitHubAccounts.isAccessError("could not connect to api.github.com"))
    }

    @Test func triesRememberedAccountFirstThenDefault() {
        let order = GitHubAccounts.attemptOrder(logins: ["a", "b", "c"], remembered: "c")
        #expect(order == ["c", nil, "a", "b"])
    }

    @Test func triesDefaultFirstWithoutMemory() {
        #expect(GitHubAccounts.attemptOrder(logins: ["a", "b"], remembered: nil) == [nil, "a", "b"])
    }
}
