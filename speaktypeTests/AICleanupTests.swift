import XCTest

@testable import speaktype

final class AICleanupTests: XCTestCase {

    private let keys = [
        AICleanup.enabledKey, AICleanup.promptKey, AICleanup.lowercaseFirstKey,
    ]

    override func setUp() {
        super.setUp()
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    override func tearDown() {
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        super.tearDown()
    }

    // MARK: - Lowercase first letter

    func testLowercasesOpeningLetter() {
        XCTAssertEqual(AICleanup.lowercaseFirst("Hey, running late"), "hey, running late")
    }

    func testLowercasesLoneI() {
        XCTAssertEqual(AICleanup.lowercaseFirst("I think so"), "i think so")
    }

    func testPreservesLeadingWhitespace() {
        XCTAssertEqual(AICleanup.lowercaseFirst("  Sure thing"), "  sure thing")
    }

    func testLeavesAcronymAlone() {
        XCTAssertEqual(AICleanup.lowercaseFirst("NASA is streaming it"), "NASA is streaming it")
    }

    func testLeavesEmailAlone() {
        XCTAssertEqual(
            AICleanup.lowercaseFirst("Roy@example.com is the address"),
            "Roy@example.com is the address")
    }

    func testLeavesURLAlone() {
        XCTAssertEqual(AICleanup.lowercaseFirst("Example.com/docs"), "Example.com/docs")
    }

    func testLeavesAlreadyLowercaseAlone() {
        XCTAssertEqual(AICleanup.lowercaseFirst("sounds good"), "sounds good")
    }

    func testEmptyStringIsSafe() {
        XCTAssertEqual(AICleanup.lowercaseFirst(""), "")
    }

    // MARK: - Lowercase every sentence

    func testLowercasesEverySentenceNotJustTheFirst() {
        XCTAssertEqual(
            AICleanup.lowercaseFirst("Hey. Can you send it? Thanks!"),
            "hey. can you send it? thanks!")
    }

    func testLowercasesAfterLineBreaks() {
        XCTAssertEqual(AICleanup.lowercaseFirst("Hey\nRunning late"), "hey\nrunning late")
    }

    func testDoesNotLowercaseMidSentenceWords() {
        XCTAssertEqual(
            AICleanup.lowercaseFirst("We ship on Friday. Tell Roy"),
            "we ship on Friday. tell Roy")
    }

    func testLeavesAcronymStartingLaterSentence() {
        XCTAssertEqual(AICleanup.lowercaseFirst("ok. NASA is down"), "ok. NASA is down")
    }

    func testLeavesURLStartingLaterSentence() {
        XCTAssertEqual(
            AICleanup.lowercaseFirst("check this. Example.com/docs"),
            "check this. Example.com/docs")
    }

    // MARK: - Pronoun "I"

    func testLowercasesStandalonePronoun() {
        XCTAssertEqual(AICleanup.lowercasePronounI("roy and I are here"), "roy and i are here")
    }

    func testLowercasesPronounContractions() {
        XCTAssertEqual(
            AICleanup.lowercasePronounI("I'll be there, I'm late"), "i'll be there, i'm late")
    }

    func testLeavesAcronymContainingI() {
        XCTAssertEqual(AICleanup.lowercasePronounI("the IRS called"), "the IRS called")
    }

    func testLeavesWordStartingWithI() {
        XCTAssertEqual(AICleanup.lowercasePronounI("India is big"), "India is big")
    }

    // MARK: - Restoring dropped sentence enders

    func testRestoresDroppedQuestionMark() {
        XCTAssertEqual(
            AICleanup.restoreSentenceEnders(
                in: "can you send the deck i need it", from: "Can you send the deck? I need it."),
            "can you send the deck? i need it")
    }

    func testReplacesPeriodWithOriginalQuestionMark() {
        XCTAssertEqual(
            AICleanup.restoreSentenceEnders(
                in: "did you see it. it broke", from: "Did you see it? It broke."),
            "did you see it? it broke")
    }

    func testDoesNotDoubleUpPunctuation() {
        XCTAssertEqual(
            AICleanup.restoreSentenceEnders(in: "what? really", from: "What? Really?"),
            "what? really?")
    }

    func testRestoresExclamation() {
        XCTAssertEqual(
            AICleanup.restoreSentenceEnders(in: "wow that is wild", from: "Wow! That is wild."),
            "wow! that is wild")
    }

    func testRestoreSurvivesDeletedWords() {
        XCTAssertEqual(
            AICleanup.restoreSentenceEnders(in: "can you look", from: "Um, can you, uh, look?"),
            "can you look?")
    }

    func testRestoreLeavesPeriodsAlone() {
        XCTAssertEqual(
            AICleanup.restoreSentenceEnders(in: "hey there", from: "Hey there."), "hey there")
    }

    func testRestoreHandlesEmptyOutput() {
        XCTAssertEqual(AICleanup.restoreSentenceEnders(in: "", from: "What?"), "")
    }

    // MARK: - Line breaks

    func testFlattensInventedLineBreaks() {
        XCTAssertEqual(
            AICleanup.matchLineBreaks(in: "can you?\ni mean\nno rush", from: "Can you? I mean. No rush"),
            "can you? i mean no rush")
    }

    func testKeepsLineBreaksTheUserDictated() {
        XCTAssertEqual(AICleanup.matchLineBreaks(in: "one\ntwo", from: "One\nTwo"), "one\ntwo")
    }

    func testLineBreakPassIsNoOpOnFlatText() {
        XCTAssertEqual(AICleanup.matchLineBreaks(in: "hey there", from: "Hey there"), "hey there")
    }

    // MARK: - Prompt persistence

    func testPromptDefaultsToShippedInstructions() {
        XCTAssertEqual(AICleanup.prompt, AICleanup.defaultPrompt)
    }

    func testDefaultPromptIsDeleteOnly() {
        let prompt = AICleanup.defaultPrompt.lowercased()
        XCTAssertTrue(prompt.contains("lowercase"))
        XCTAssertTrue(prompt.contains("group chat"))
        XCTAssertTrue(prompt.contains("only delete"))
        XCTAssertTrue(prompt.contains("never add"))
    }

    func testCustomPromptOverridesDefault() {
        UserDefaults.standard.set("all caps like a lunatic", forKey: AICleanup.promptKey)
        XCTAssertEqual(AICleanup.prompt, "all caps like a lunatic")
    }

    func testBlankPromptFallsBackToDefault() {
        UserDefaults.standard.set("   \n ", forKey: AICleanup.promptKey)
        XCTAssertEqual(AICleanup.prompt, AICleanup.defaultPrompt)
    }

    // MARK: - Toggles

    func testCleanupAndLowercaseDefaultOn() {
        XCTAssertTrue(AICleanup.isEnabled)
        XCTAssertTrue(AICleanup.lowercaseFirstEnabled)
    }

    func testLowercaseToggleOffLeavesTextUntouched() async {
        UserDefaults.standard.set(false, forKey: AICleanup.enabledKey)
        UserDefaults.standard.set(false, forKey: AICleanup.lowercaseFirstKey)
        let result = await AICleanup.apply(to: "Hey there")
        XCTAssertEqual(result, "Hey there")
    }

    func testLowercaseStillAppliesWithAICleanupOff() async {
        UserDefaults.standard.set(false, forKey: AICleanup.enabledKey)
        let result = await AICleanup.apply(to: "Hey there")
        XCTAssertEqual(result, "hey there")
    }

    // MARK: - Removal-only guard

    func testAcceptsFillerRemoval() {
        XCTAssertTrue(
            AICleanup.removesOnly(
                "i wanted to ask about the meeting",
                from: "Um, I wanted to, uh, ask about the the meeting."))
    }

    func testAcceptsPunctuationAndCaseChanges() {
        XCTAssertTrue(AICleanup.removesOnly("hey there", from: "Hey, there."))
    }

    func testRejectsAddedWord() {
        XCTAssertFalse(AICleanup.removesOnly("hey there friend", from: "Hey there."))
    }

    func testRejectsSynonymSwap() {
        XCTAssertFalse(AICleanup.removesOnly("i'm running late", from: "I am running late."))
    }

    func testRejectsChattyAnswerInsteadOfCleanup() {
        XCTAssertFalse(
            AICleanup.removesOnly(
                "Sure, I can help you with that.", from: "remind me to call mom"))
    }

    func testRejectsEmptyOutput() {
        XCTAssertFalse(AICleanup.removesOnly("   ", from: "hey there"))
    }

    func testAcceptsRepeatedWordsThatWereActuallySpoken() {
        XCTAssertTrue(AICleanup.removesOnly("it was very very good", from: "it was very very good"))
    }

    func testKeepsEmailIntact() {
        XCTAssertTrue(
            AICleanup.removesOnly(
                "send it to roy@example.com", from: "Um, send it to roy@example.com."))
    }

    func testRewriteReturnsOriginalWhenModelUnavailable() async {
        guard !AICleanup.isAvailable else { return }
        let result = await AICleanup.rewrite("Hello there.")
        XCTAssertEqual(result, "Hello there.")
    }
}
