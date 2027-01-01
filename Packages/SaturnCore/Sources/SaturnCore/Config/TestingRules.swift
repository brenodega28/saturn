public enum TestingRules {
    public static let builder = """
        - Test each behaviour once, at the cheapest level that can catch it breaking.
        - A change an existing test already covers needs no new one. Otherwise extend or parameterize an existing test before adding one.
        - You may edit an existing test when behaviour changes, but it must not lose coverage.
        - Skip trivial code: getters, constants, plain forwarding, wording.
        - No real sleeps: wait on a condition or use a fake clock.
        - Use real processes and network only in end-to-end tests.
        - While building, run only the affected tests.
        """

    public static let reviewer = """
        - Pin redundant, trivial or slow tests (category `tests`).
        - Unless the project is in yolo mode, pin behaviour left uncovered (category `tests`).
        - A test edit is fine by itself. It is a defect only when it loses coverage: an assertion weakened, or a test disabled, skipped or deleted with nothing replacing it.
        """

    public static let qa = """
        - Start from the check results Saturn already recorded.
        - Run only what they don't cover: the end-to-end flow, suites no check ran, or code that differs from the tree they ran on.
        - Never rerun a suite that already passed on the same code.
        """
}
