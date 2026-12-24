import AVFoundation
import XCTest
@testable import FaleMenos

final class ModelSetupTests: XCTestCase {
    private let suite = "com.github.fonsecajr.falemenos.test." + UUID().uuidString
    private var prefs: UserDefaults { UserDefaults(suiteName: suite)! }
    override func tearDown() {
        prefs.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testAutomaticPunctuationDefaultsOnAndPersistsBothWays() {
        let first = prefs
        XCTAssertTrue(first.automaticPunctuation)
        first.automaticPunctuation.toggle()
        XCTAssertFalse(prefs.automaticPunctuation)
        prefs.automaticPunctuation.toggle()
        XCTAssertTrue(first.automaticPunctuation)
    }

    func testUpgradeKeepsExplicitOptOutAndOtherPreferences() {
        prefs.set(false, forKey: "automaticPunctuation")
        prefs.set(true, forKey: "practiceIntroduced")
        XCTAssertFalse(prefs.automaticPunctuation)
        prefs.automaticPunctuation = true
        XCTAssertTrue(prefs.bool(forKey: "automaticPunctuation"))
        XCTAssertTrue(prefs.bool(forKey: "practiceIntroduced"))
    }

    func testSettingsLinksFollowTheVisiblePermissionStep() {
        XCTAssertEqual(SetupAccess.Step.accessibility.settingsURL?.absoluteString,
                       "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        XCTAssertEqual(SetupAccess.Step.inputMonitoring.settingsURL?.query, "Privacy_ListenEvent")
        XCTAssertEqual(SetupAccess.Step.camera.settingsURL?.query, "Privacy_Camera")
        XCTAssertNil(SetupAccess.Step.ready.settingsURL)
        XCTAssertNil(SetupAccess.Step.reconnect.settingsURL)
    }

    func testPermissionActionOnlyRequestsTheNextMissingPermission() {
        XCTAssertEqual(SetupAccess(needsAccessibility: true, camera: .notDetermined).action, "Abrir Privacidade e Segurança")
        XCTAssertEqual(SetupAccess(needsAccessibility: true, camera: .authorized).action, "Abrir Privacidade e Segurança")
        XCTAssertEqual(SetupAccess(needsAccessibility: false, camera: .notDetermined).action, "Permitir acesso à câmera")
        XCTAssertEqual(SetupAccess(needsAccessibility: false, camera: .denied).action, "Abrir ajustes da câmera")
        XCTAssertEqual(SetupAccess(needsAccessibility: false, camera: .authorized).step, .ready)
    }

    func testAccessibilityThenShortcutThenCameraGuidance() {
        for camera in [AVAuthorizationStatus.notDetermined, .denied, .authorized] {
            let first = SetupAccess(needsAccessibility: true, camera: camera,
                                    needsInputMonitoring: true, needsShortcutRetry: true)
            XCTAssertEqual(SetupAccess.privacySection, "Privacidade e Segurança")
            if #available(macOS 27, *) {
                XCTAssertEqual(first.pane, "Controle do Dispositivo e Acesso a Dados")
            } else {
                XCTAssertEqual(first.pane, "Acessibilidade")
            }
            let input = SetupAccess(needsAccessibility: false, camera: camera,
                                    needsInputMonitoring: true, needsShortcutRetry: true)
            XCTAssertEqual(input.pane, "Monitoração de Entrada")
            XCTAssertEqual(input.action, "Abrir Ajustes de Monitoração de Entrada")
            let shortcut = SetupAccess(needsAccessibility: false, camera: camera, needsShortcutRetry: true)
            XCTAssertNil(shortcut.pane)
            XCTAssertEqual(shortcut.action, "Verificar a tecla Option direita")
            let last = SetupAccess(needsAccessibility: false, camera: camera)
            XCTAssertNil(last.pane)
            XCTAssertEqual(last.step, camera == .authorized ? .ready : .camera)
        }
    }

    @MainActor
    func testPracticePublishesIntermediatePermissionsAndCameraDenial() {
        let session = PracticeSession(reader: Reader(), prefs: prefs)
        defer { session.dispose() }
        var current = SetupAccess(needsAccessibility: true, camera: .notDetermined)
        session.inspectAccess = { current }
        session.refreshAccess()
        XCTAssertTrue(session.needsPermission)
        XCTAssertEqual(session.setupAccess.step, .accessibility)
        current = SetupAccess(needsAccessibility: false, camera: .notDetermined, needsInputMonitoring: true)
        session.refreshAccess()
        XCTAssertEqual(session.setupAccess.step, .inputMonitoring)
        current = SetupAccess(needsAccessibility: false, camera: .notDetermined, needsShortcutRetry: true)
        session.refreshAccess()
        XCTAssertEqual(session.setupAccess.step, .reconnect)
        current = SetupAccess(needsAccessibility: false, camera: .notDetermined)
        session.refreshAccess()
        XCTAssertEqual(session.setupAccess.action, "Permitir acesso à câmera")
        current = SetupAccess(needsAccessibility: false, camera: .denied)
        session.refreshAccess()
        XCTAssertTrue(session.needsPermission)
        XCTAssertEqual(session.setupAccess.action, "Abrir ajustes da câmera")
        current = SetupAccess(needsAccessibility: false, camera: .authorized)
        session.refreshAccess()
        XCTAssertFalse(session.needsPermission)
        XCTAssertFalse(session.active)
        current = SetupAccess(needsAccessibility: true, camera: .authorized)
        session.refreshAccess()
        XCTAssertTrue(session.needsPermission)
        XCTAssertEqual(session.setupAccess.step, .accessibility)
    }

    @MainActor
    func testNextRequiresAccessibilityEvenWithCameraAccess() {
        let session = PracticeSession(reader: Reader(), prefs: prefs)
        defer { session.dispose() }
        var inspections = 0
        var current = SetupAccess(needsAccessibility: true, camera: .authorized)
        session.inspectAccess = { inspections += 1; return current }
        session.onPermissions = { XCTFail("Rechecking should never request permission") }
        session.refreshAccess()
        XCTAssertFalse(session.showAccessRecovery)
        session.refreshAccess(recheck: true)
        XCTAssertEqual(inspections, 2)
        XCTAssertTrue(session.showAccessRecovery)
        session.refreshAccess()
        XCTAssertTrue(session.showAccessRecovery)
        current = SetupAccess(needsAccessibility: false, camera: .authorized)
        session.refreshAccess(recheck: true)
        XCTAssertEqual(inspections, 4)
        XCTAssertFalse(session.showAccessRecovery)
        XCTAssertFalse(session.needsPermission)
        XCTAssertFalse(session.active)
    }

    @MainActor
    func testReturnFromSettingsAndNextRequireBothPermissions() {
        let session = PracticeSession(reader: Reader(), prefs: prefs)
        defer { session.dispose() }
        var access = SetupAccess(needsAccessibility: true, camera: .notDetermined)
        session.inspectAccess = { access }
        session.onPermissions = { XCTFail("Next should only inspect permissions") }
        session.refreshAccess(recheck: true)
        XCTAssertTrue(session.showAccessRecovery)
        XCTAssertTrue(session.needsPermission)
        access = SetupAccess(needsAccessibility: false, camera: .notDetermined)
        session.refreshAccess()
        XCTAssertFalse(session.setupAccess.opensSettings)
        XCTAssertFalse(session.showAccessRecovery)
        access = SetupAccess(needsAccessibility: false, camera: .denied)
        session.refreshAccess(recheck: true)
        XCTAssertTrue(session.setupAccess.opensSettings)
        XCTAssertTrue(session.needsPermission)
        XCTAssertTrue(session.showAccessRecovery)
        access = SetupAccess(needsAccessibility: false, camera: .authorized)
        session.refreshAccess(recheck: true)
        XCTAssertFalse(session.needsPermission)
        XCTAssertFalse(session.showAccessRecovery)
        XCTAssertFalse(session.active)
    }

    @MainActor
    func testPermissionRefreshLeavesActiveCaptureAlone() {
        let session = PracticeSession(reader: Reader(), prefs: prefs)
        defer { session.dispose() }
        let ready = SetupAccess(needsAccessibility: false, camera: .authorized)
        session.inspectAccess = { ready }
        session.refreshAccess()
        session.cue = .recording
        session.inspectAccess = { XCTFail("Unexpected inspection during capture"); return nil }
        XCTAssertNil(session.refreshAccess())
        XCTAssertEqual(session.setupAccess, ready)
        XCTAssertEqual(session.cue, .recording)
    }
}
