import XCTest
@testable import VerbCore

final class HarnessPolicyTests: XCTestCase {
    func testSettingsWithoutSubscriptionChoicesKeepTheRestAndRememberAModelPerProvider() throws {
        var saved = Settings(); saved.language = .it; saved.cleanupProvider = .endpoint; saved.allowRemoteProcessing = false
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as! [String: Any]
        json.removeValue(forKey: "harness")
        var settings = try JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(settings.language, .it); XCTAssertEqual(settings.cleanupProvider, .endpoint); XCTAssertFalse(settings.allowRemoteProcessing)
        settings.harnessOptions.provider = .claude; settings.harnessOptions.model = "haiku"
        settings.harnessOptions.provider = .codex; settings.harnessOptions.model = "account-model"
        settings = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
        settings.harnessOptions.provider = .claude; XCTAssertEqual(settings.harnessOptions.model, "haiku")
        settings.harnessOptions.provider = .codex; XCTAssertEqual(settings.harnessOptions.model, "account-model")
    }
    func testAnOptionAClaudeCodeDoesNotKnowIsReadFromWhatItPrints() {
        XCTAssertTrue(HarnessPolicy.refusesAnOption("error: unknown option '--setting-sources'\n"))
        XCTAssertFalse(HarnessPolicy.refusesAnOption("error: unknown model gpt-x"))
        XCTAssertFalse(HarnessPolicy.refusesAnOption(nil))
    }

    func testAModelNamedWithoutATagIsItsLatest() {
        XCTAssertTrue(OllamaModel.isInstalled("gemma3", in: ["gemma3:latest"]))
        XCTAssertTrue(OllamaModel.isInstalled("gemma3:latest", in: ["gemma3"]))
        XCTAssertTrue(OllamaModel.isInstalled("qwen3:4b", in: ["gemma3:latest", "qwen3:4b"]))
        XCTAssertFalse(OllamaModel.isInstalled("gemma3", in: ["gemma3:4b"]), "another tag is another model")
        XCTAssertFalse(OllamaModel.isInstalled("gemma3:4b", in: ["gemma3:latest"]))
        XCTAssertTrue(OllamaModel.isInstalled("localhost:5000/gemma3", in: ["localhost:5000/gemma3:latest"]), "a port is not a tag")
        var settings = Settings(); settings.cleanupProvider = .local; settings.cleanupModel = "gemma3"
        XCTAssertNil(WriterProblem.of(settings, ollamaInstalled: true, localModels: ["gemma3:latest"], cliFound: false, cliModels: nil))
    }

    func testARequestOrAnEditWithNoUsableWriterNamesTheCause() {
        var settings = Settings()
        let model = settings.cleanupModel
        func problem(ollama: Bool = true, local: [String]? = nil, cli: Bool = true, cliModels: [String]? = nil) -> WriterProblem? {
            WriterProblem.of(settings, ollamaInstalled: ollama, localModels: local, cliFound: cli, cliModels: cliModels)
        }
        settings.cleanupProvider = .off
        XCTAssertEqual(problem(), .off)
        settings.cleanupProvider = .local
        XCTAssertEqual(problem(ollama: false), .noOllama)
        XCTAssertNil(problem(), "the list isn’t read yet: the call tries, and says what is wrong")
        XCTAssertEqual(problem(local: []), .notDownloaded, "read, and the model isn’t there")
        XCTAssertNil(problem(local: [model]))
        settings.cleanupProvider = .endpoint; settings.cleanupEndpoint = "https://api.groq.com/openai/v1/chat/completions"; settings.hostedCleanupModel = "llama"
        XCTAssertEqual(problem(), .remoteOff)
        settings.allowRemoteProcessing = true
        XCTAssertNil(problem())
        settings.hostedCleanupModel = " "
        XCTAssertEqual(problem(), .notSetUp)
        settings.hostedCleanupModel = "llama"; settings.cleanupEndpoint = "not an address"
        XCTAssertEqual(problem(), .notSetUp)
        settings.allowRemoteProcessing = false; settings.cleanupEndpoint = "http://127.0.0.1:1234/v1/chat/completions"
        XCTAssertNil(problem(), "a server on this Mac needs no permission")
        settings.hostedCleanupModel = "gpt-oss:120b-cloud"
        XCTAssertEqual(problem(), .remoteOff)
        settings.cleanupProvider = .harness; settings.harnessOptions.model = "haiku"
        XCTAssertEqual(problem(), .remoteOff)
        settings.allowRemoteProcessing = true
        XCTAssertEqual(problem(cli: false), .notSetUp)
        XCTAssertNil(problem(), "the CLI’s models aren’t read yet")
        XCTAssertNil(problem(cliModels: ["haiku"]))
        XCTAssertEqual(problem(cliModels: ["sonnet"]), .notSetUp)
        settings.harnessOptions.model = ""
        XCTAssertEqual(problem(), .notSetUp)
    }
    func testWhatAToolPrintedStaysOutOfTheMessage() {
        let failed = VerbError("The CLI failed (1).", detail: "  no access for /Users/anna\n")
        XCTAssertEqual(failed.message, "The CLI failed (1)."); XCTAssertEqual(failed.localizedDescription, "The CLI failed (1).")
        XCTAssertEqual(failed.detail, "no access for /Users/anna")
        XCTAssertNil(VerbError("The CLI failed (1).", detail: " \n").detail)
        // Verb's own advice to sign in is part of what it says.
        let signedOut = VerbError("The CLI failed (1).", detail: HarnessPolicy.notSignedIn)
        XCTAssertEqual(signedOut.message, "The CLI failed (1). " + HarnessPolicy.notSignedIn); XCTAssertNil(signedOut.detail)
    }
    func testTheWriterInTheLogIsTheOneReallyUsed() {
        var settings = Settings()
        XCTAssertEqual(settings.writerDescription, "local, qwen3:4b-instruct-2507-q4_K_M")
        // The stored Ollama model stays behind a subscription CLI: the log names the CLI's own.
        settings.cleanupProvider = .harness; settings.harnessOptions.provider = .claude; settings.harnessOptions.model = "haiku"
        XCTAssertEqual(settings.writerDescription, "harness claude, haiku")
        settings.harnessOptions.model = ""
        XCTAssertEqual(settings.writerDescription, "harness claude, no model")
        settings.cleanupProvider = .endpoint; settings.cleanupEndpoint = "https://user:secret@example.com/v1"; settings.hostedCleanupModel = "llama-3.3-70b"
        XCTAssertEqual(settings.writerDescription, "endpoint, llama-3.3-70b")
        settings.cleanupProvider = .off
        XCTAssertEqual(settings.writerDescription, "off")
    }
    func testOnlyClaudeCodeAnswersMaySearchTheWeb() {
        var settings = Settings()
        XCTAssertFalse(HarnessPolicy.answersMaySearch(settings), "A model on this Mac never searches")
        settings.cleanupProvider = .harness; settings.harnessOptions.provider = .claude
        XCTAssertTrue(HarnessPolicy.answersMaySearch(settings))
        for provider in HarnessProvider.allCases where provider != .claude {
            settings.harnessOptions.provider = provider
            XCTAssertFalse(HarnessPolicy.answersMaySearch(settings), provider.title)
        }
        settings.harnessOptions.provider = .claude; settings.cleanupProvider = .endpoint
        XCTAssertFalse(HarnessPolicy.answersMaySearch(settings), "A server never searches")
    }
    func testClaudeCodeStartsOnHaikuOnlyWhenNoModelIsChosenAndTheCLIListsIt() {
        let haiku = HarnessModel(id: "haiku", name: "Haiku 4.5"), opus = HarnessModel(id: "opus", name: "Opus")
        let claude = HarnessCatalog(provider: .claude, executable: "/x/claude", models: [opus, haiku], account: "", source: "")
        XCTAssertEqual(claude.startingModel(current: ""), "haiku")
        XCTAssertNil(claude.startingModel(current: "opus"), "a model already chosen stays")
        XCTAssertNil(HarnessCatalog(provider: .claude, executable: "/x/claude", models: [opus], account: "", source: "").startingModel(current: ""))
        XCTAssertNil(HarnessCatalog(provider: .codex, executable: "/x/codex", models: [haiku], account: "", source: "").startingModel(current: ""))
    }
    func testSubscriptionModeRejectsAPIAndLoggedOutAccounts() throws {
        XCTAssertThrowsError(try HarnessPolicy.subscriptionAccount(.claude, ["loggedIn": true, "authMethod": "api_key", "apiProvider": "firstParty", "subscriptionType": "pro"]))
        XCTAssertThrowsError(try HarnessPolicy.subscriptionAccount(.claude, ["loggedIn": false]))
        XCTAssertThrowsError(try HarnessPolicy.subscriptionAccount(.codex, ["type": "apiKey"]))
        XCTAssertThrowsError(try HarnessPolicy.subscriptionAccount(.copilot, ["isAuthenticated": false]))
        XCTAssertEqual(try HarnessPolicy.subscriptionAccount(.codex, ["type": "chatgpt"]), "ChatGPT subscription")
        for value in ["", "--model", "two words", "model\ncommand"] { XCTAssertThrowsError(try HarnessPolicy.validateModel(value)) }
        try HarnessPolicy.validateModel("claude-opus-5[1m]")
    }
    func testAFailedCLISaysWhyFromWhatItPrinted() {
        let codex = """
        {"type":"thread.started","thread_id":"0199"}
        {"type":"turn.started"}
        {"type":"error","message":"You've hit your usage limit. Try again at 11:05."}
        {"type":"turn.failed","error":{"message":"You've hit your usage limit. Try again at 11:05."}}
        """
        XCTAssertEqual(HarnessPolicy.failureReason(output: codex), "You've hit your usage limit. Try again at 11:05.")
        XCTAssertEqual(HarnessPolicy.failureReason(output: #"{"type":"result","subtype":"error_during_execution","is_error":true,"result":"Model not available"}"#), "Model not available")
        XCTAssertEqual(HarnessPolicy.failureReason(output: "Loading…\nerror: unknown model gpt-x\n"), "error: unknown model gpt-x")
        XCTAssertNil(HarnessPolicy.failureReason(output: ""))
        XCTAssertNil(HarnessPolicy.failureReason(output: #"{"type":"turn.started"}"#), "an event that names no error says nothing")
        let account = """
        {
          "loggedIn": false,
          "authMethod": "none"
        }
        """
        XCTAssertEqual(HarnessPolicy.failureReason(output: account), HarnessPolicy.notSignedIn, "an account check over several lines, with no one signed in")
    }
}
