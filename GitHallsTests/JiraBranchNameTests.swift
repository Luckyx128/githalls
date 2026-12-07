//
//  JiraBranchNameTests.swift
//  GitHallsTests
//

import Testing
import Foundation
@testable import GitHalls

struct JiraBranchNameTests {
    private func issue(key: String, type: String, summary: String = "Anything at all") -> JiraIssue {
        JiraIssue(key: key, summary: summary, status: "To Do", statusCategory: "new",
                  type: type, priority: nil, updated: Date())
    }

    @Test(arguments: [
        ("Bug", "SWEB-12903", "fix-SWEB-12903"),
        ("Story", "SWEB-12903", "feature-SWEB-12903"),
        ("Task", "SWEB-12903", "feature-SWEB-12903")
    ])
    func namesTheBranchAfterTheTypeAndTheKey(type: String, key: String, expected: String) {
        #expect(JiraBranchName.suggest(for: issue(key: key, type: type)) == expected)
    }

    @Test func keepsTheKeyExactlyAsJiraSpellsIt() {
        #expect(JiraBranchName.suggest(key: "SWEB-12903", jiraType: "Story") == "feature-SWEB-12903")
    }

    @Test func dropsTheSummaryEntirely() {
        let long = issue(key: "ABC-1", type: "Task",
                         summary: "A summary long enough to have been a slug before")
        #expect(JiraBranchName.suggest(for: long) == "feature-ABC-1")
    }

    @Test(arguments: ["Spike", ""])
    func usesFeatureForAnIssueTypeItDoesNotKnow(type: String) {
        #expect(JiraBranchName.suggest(key: "ABC-9", jiraType: type) == "feature-ABC-9")
    }

    @Test func usesFeatureWhenThereIsNoTypeAtAll() {
        #expect(JiraBranchName.suggest(key: "ABC-9", jiraType: nil) == "feature-ABC-9")
    }

    @Test func collapsesWhatGitWouldRefuseInAKey() {
        #expect(JiraBranchName.suggest(key: "  ABC 9  ", jiraType: "Story") == "feature-ABC-9")
    }

    @Test func fallsBackToTheTypeAloneWhenNothingSurvivesTheKey() {
        #expect(JiraBranchName.suggest(key: "~~~", jiraType: "Bug") == "fix")
    }
}

struct JiraBranchTypeTests {
    @Test(arguments: [
        ("Bug", "fix"), ("Defect", "fix"),
        ("Story", "feature"), ("Epic", "feature"), ("New Feature", "feature"), ("Improvement", "feature"),
        ("Task", "feature"), ("Sub-task", "feature")
    ])
    func mapsTheEnglishTypesJiraShipsWith(type: String, expected: String) {
        #expect(JiraBranchType.of(type) == expected)
    }

    @Test(arguments: [
        ("Erro", "fix"), ("Defeito", "fix"),
        ("História", "feature"), ("Épico", "feature"), ("Melhoria", "feature"),
        ("Nova Funcionalidade", "feature"),
        ("Tarefa", "feature"), ("Subtarefa", "feature")
    ])
    func mapsThePortugueseNamesTheProjectActuallyUses(type: String, expected: String) {
        #expect(JiraBranchType.of(type) == expected)
    }

    @Test(arguments: ["BUG", "bug", "  Bug  "])
    func ignoresCaseAndSurroundingSpace(type: String) {
        #expect(JiraBranchType.of(type) == "fix")
    }

    @Test(arguments: [("HISTÓRIA", "feature"), ("historia", "feature"), ("Manutenção", "chore")])
    func ignoresAccents(type: String, expected: String) {
        #expect(JiraBranchType.of(type) == expected)
    }

    @Test(arguments: [
        ("Bug de Produção", "fix"),
        ("Story - Frontend", "feature"),
        ("Tarefa técnica", "feature")
    ])
    func readsACompoundTypeByItsWords(type: String, expected: String) {
        #expect(JiraBranchType.of(type) == expected)
    }

    @Test func readsWordsAndNotSubstrings() {
        // "Debug tooling" contains "bug" and is not a bug.
        #expect(JiraBranchType.of("Debug tooling") == "feature")
    }

    @Test(arguments: ["Spike", "", "   "])
    func fallsBackToFeatureForATypeItDoesNotKnow(type: String) {
        #expect(JiraBranchType.of(type) == "feature")
    }
}

/// Most cards are a plain Task: what the work is has to come from the title.
struct JiraBranchTypeFromTitleTests {
    @Test(arguments: [
        ("Task", "(Back) Corrigir cálculo do frete", "fix"),
        ("Tarefa", "Correção na emissão de MTR", "fix"),
        ("Subtarefa", "Tela de ordem de serviço quebrando ao salvar", "fix"),
        ("Task", "Erro 500 ao gerar CDF", "fix"),
        ("Task", "fix: login with two accounts", "fix"),
        ("Task", "Refatorar serviço de holerite", "chore"),
        ("Tarefa", "Atualizar dependências do front", "chore"),
        ("Task", "(Back) Criar PDF da Proposta", "feature"),
        ("Task", "(APP) Incluir fluxo de registrar conversa", "feature"),
        ("Task", "Ajustar pdf medição para considerar o valor do fornecedor", "feature")
    ])
    func aGenericCardIsReadByItsTitle(type: String, summary: String, expected: String) {
        #expect(JiraBranchType.of(type, summary: summary) == expected)
    }

    @Test func aTypeThatSaysWhatTheWorkIsWinsOverTheTitle() {
        #expect(JiraBranchType.of("Story", summary: "Corrigir texto do botão") == "feature")
        #expect(JiraBranchType.of("Bug", summary: "Criar validação de CNPJ") == "fix")
    }

    @Test func aFixWinsOverAChore() {
        #expect(JiraBranchType.of("Task", summary: "Corrigir dependência quebrada") == "fix")
    }

    @Test func wholeWordsOnlyForFix() {
        // "Fixar" is to pin, not to fix.
        #expect(JiraBranchType.of("Task", summary: "Fixar cabeçalho da tabela") == "feature")
    }

    @Test func theSuggestedNameReadsTheTitleToo() {
        let issue = JiraIssue(key: "SWEB-7700", summary: "Corrigir filtro de período", status: "To Do",
                              statusCategory: "new", type: "Task", priority: nil, updated: Date())
        #expect(JiraBranchName.suggest(for: issue) == "fix-SWEB-7700")
    }
}
