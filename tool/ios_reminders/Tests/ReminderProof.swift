// The parts of phone reminders only a real iOS can prove, driven from
// outside the app the way a person would: the system's own permission
// question, the lock screen, the app killed, the phone restarted,
// notifications switched off and on again in iPhone Settings.
//
// run.sh seeds the app, runs these one at a time and reads what iOS itself
// stored for the app in between. Each test is one sitting with the phone.
import XCTest

final class ReminderProof: XCTestCase {
  private let env = ProcessInfo.processInfo.environment
  private lazy var app = XCUIApplication(bundleIdentifier: env["BUNDLE"]!)
  private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
  private let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")

  override func setUp() { continueAfterFailure = false }

  /// What was on screen when something was missing, in words and as a picture.
  override func record(_ issue: XCTIssue) {
    shot("screen")
    let seen = app.state == .runningForeground ? app.debugDescription : springboard.debugDescription
    try? seen.write(toFile: env["OUT"]! + "/screen.txt", atomically: true, encoding: .utf8)
    super.record(issue)
  }

  private func shot(_ name: String) {
    let png = XCUIScreen.main.screenshot().pngRepresentation
    try? png.write(to: URL(fileURLWithPath: env["OUT"]!).appendingPathComponent("\(name).png"))
  }

  private func any(_ root: XCUIApplication, _ text: String) -> XCUIElement {
    root.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
  }

  /// Flutter draws lists lazily: scroll until the words exist, then tap.
  private func tapText(_ text: String, in root: XCUIApplication? = nil) {
    let root = root ?? app
    // The button itself, not a sentence that mentions it.
    let exact = root.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] %@", text)).firstMatch
    let e = exact.waitForExistence(timeout: 3) ? exact : any(root, text)
    for _ in 0..<8 where !(e.exists && e.isHittable) {
      if e.waitForExistence(timeout: 2), e.isHittable { break }
      root.swipeUp(velocity: .slow)
      sleep(1) // a tap on a page still moving lands somewhere else
    }
    XCTAssertTrue(e.exists, "no \"\(text)\" on screen")
    e.tap()
  }

  private var question: XCUIElement { springboard.alerts.firstMatch }

  /// Google's consent form or Apple's tracking question, where one comes up:
  /// not what this is about.
  private func openApp() {
    app.launch()
    sleep(8)
  }

  /// The app's own card first; iOS only asks once she taps it.
  func test1Allow() {
    openApp()
    XCTAssertFalse(question.exists, "iOS asked at launch, before anyone wanted a reminder")
    shot("1_card_first")
    tapText("Turn on reminders")
    XCTAssertTrue(question.waitForExistence(timeout: 10), "iOS never asked")
    shot("2_ios_asks")
    question.buttons["Allow"].tap()
    sleep(3)
    shot("3_after_allow")
  }

  func test1Deny() {
    openApp()
    tapText("Turn on reminders")
    XCTAssertTrue(question.waitForExistence(timeout: 10), "iOS never asked")
    question.buttons.matching(NSPredicate(format: "label CONTAINS 'Allow' AND label != 'Allow'")).firstMatch.tap()
    sleep(3)
    shot("denied_1")
  }

  /// Settings in the app says so and takes her to iPhone Settings; once it is
  /// switched on there, coming back is enough.
  func test2FixInSettings() {
    // A simulator's very first look at iPhone Settings always lands on its
    // front page; a phone has had that long ago.
    settings.launch()
    sleep(6)
    openApp()
    tapText(env["SETTINGS_TAB"]!)
    sleep(2)
    XCTAssertTrue(any(app, "in iPhone Settings").waitForExistence(timeout: 5), "the app doesn't say they are off")
    shot("denied_2_app_says_so")
    tapText("Open iPhone Settings")
    XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 15), "iPhone Settings didn't open")
    sleep(3)
    shot("denied_3_ios_settings")
    let allow = settings.switches.matching(NSPredicate(format: "label CONTAINS[c] 'Allow Notifications'")).firstMatch
    // A phone goes straight to the app's page. The simulator's Settings stops
    // at its front page, so there the rest of the way is by hand.
    for step in ["Apps", env["APP_TITLE"]!, "Notifications"] where !allow.waitForExistence(timeout: 8) {
      let row = settings.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] %@ OR label BEGINSWITH[c] %@", step, step + ",")).firstMatch
      for _ in 0..<6 where !(row.exists && row.isHittable) { settings.swipeUp(velocity: .slow) }
      if row.exists { row.tap(); sleep(3); shot("denied_3_then_\(step.lowercased())") }
    }
    XCTAssertTrue(allow.waitForExistence(timeout: 10), "no Allow Notifications switch for the app")
    allow.tap()
    if allow.value as? String == "0" { allow.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap() }
    sleep(1)
    shot("denied_4_switched_on")
    app.activate()
    sleep(4)
    shot("denied_5_back")
    XCTAssertFalse(any(app, "off for").exists, "the app still says they are off")
  }

  /// Opens the app so it can look again, then leaves it closed.
  func testOpenAndClose() {
    for _ in 0..<(Int(env["TIMES"] ?? "1")!) {
      openApp()
      app.terminate()
      sleep(1)
    }
  }

  /// The app is closed (and after a restart was never opened): wait for iOS
  /// to show the reminder, read it, tap it.
  func testWaitAndTap() {
    let name = env["SHOT"] ?? "fired"
    XCTAssertNotEqual(app.state, .runningForeground)
    springboard.activate()
    let note = any(springboard, env["TITLE"]!)
    XCTAssertTrue(note.waitForExistence(timeout: Double(env["WAIT"] ?? "240")!), "iOS never showed \"\(env["TITLE"]!)\"")
    usleep(600_000) // the banner slides in
    shot("\(name)_1_shown")
    let words = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", env["TITLE"]!)).allElementsBoundByIndex.map { $0.label }
    try? words.joined(separator: "\n").write(toFile: env["OUT"]! + "/\(name).txt", atomically: true, encoding: .utf8)
    // iOS puts the app's own name on every notification.
    let said = words.joined().lowercased().replacingOccurrences(of: env["APP_TITLE"]!.lowercased(), with: "")
    for secret in (env["NEVER_SAYS"] ?? "").split(separator: "|") {
      XCTAssertFalse(said.contains(secret.lowercased()), "the lock screen says \"\(secret)\"")
    }
    note.tap()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), "a tap didn't open the app")
    sleep(8)
    shot("\(name)_2_opened")
    if let opens = env["OPENS"] { XCTAssertTrue(any(app, opens).waitForExistence(timeout: 10), "the tap didn't open \"\(opens)\"") }
  }
}
