import Flutter
import UIKit
import XCTest
@testable import Buzz

final class NativeCompanionWorkspaceHostTests: XCTestCase {
  @MainActor
  override func tearDown() {
    NativeCompanionWorkspaceRegistry.shared.clearOverride()
    super.tearDown()
  }

  @MainActor
  func testContainerPreservesHostedViewControllerAcrossWindowDetachAndReattach() {
    let provider = StubNativeCompanionWorkspaceProvider()
    let registry = NativeCompanionWorkspaceRegistry()
    registry.register(provider)

    let parent = UIViewController()
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = parent
    window.makeKeyAndVisible()

    let container = NativeCompanionWorkspaceContainerView(
      frame: parent.view.bounds,
      arguments: ["workspaceName": "Ops"],
      registry: registry,
      parentProvider: { parent },
      onReturnToBuzz: {}
    )

    // Initial mount attaches the hosted controller as a proper UIKit child.
    parent.view.addSubview(container)
    let firstController = container.hostedController
    XCTAssertNotNil(firstController)
    XCTAssertEqual(provider.makeCount, 1)
    XCTAssertTrue(firstController?.parent === parent)

    // Offstage swap detaches container from window: child containment detaches
    // cleanly, but the hosted UIViewController stays alive for state retention.
    container.removeFromSuperview()
    XCTAssertNil(firstController?.parent)
    XCTAssertTrue(container.hostedController === firstController)

    // Returning to the companion workspace reattaches the exact same instance.
    parent.view.addSubview(container)
    XCTAssertEqual(provider.makeCount, 1)
    XCTAssertTrue(container.hostedController === firstController)
    XCTAssertTrue(firstController?.parent === parent)

    // Session reset tears down the old controller and notifies the provider.
    container.resetHostedController()
    XCTAssertEqual(provider.makeCount, 2)
    XCTAssertFalse(container.hostedController === firstController)
    XCTAssertTrue(container.hostedController?.parent === parent)

    container.teardown()
    XCTAssertNil(container.hostedController)
  }

  @MainActor
  func testCoordinatorRoutesVisibilityResetAndReturnToBuzz() {
    let provider = StubNativeCompanionWorkspaceProvider()
    let registry = NativeCompanionWorkspaceRegistry()
    registry.register(provider)

    let messenger = CompanionHostTestMessenger()
    let coordinator = NativeCompanionWorkspaceCoordinator(
      messenger: messenger,
      registry: registry,
      parentProvider: { nil }
    )
    let container = coordinator.makeContainer(
      frame: CGRect(x: 0, y: 0, width: 390, height: 844),
      arguments: ["workspaceName": "Ops"]
    )
    XCTAssertNotNil(container.hostedController)

    var registered: Any?
    messenger.invoke("isProviderRegistered") { registered = $0 }
    XCTAssertEqual(registered as? Bool, true)

    messenger.invoke("setVisible", arguments: true) { _ in }
    XCTAssertEqual(provider.visibilityEvents, [true])
    XCTAssertTrue(coordinator.allowsShakeSwap)

    provider.allowShake = false
    XCTAssertFalse(coordinator.allowsShakeSwap)

    messenger.invoke("setVisible", arguments: false) { _ in }
    XCTAssertEqual(provider.visibilityEvents, [true, false])
    // Offstage native workspace never blocks Buzz's own shake-to-swap.
    XCTAssertTrue(coordinator.allowsShakeSwap)
    provider.allowShake = true

    provider.lastReturnHandler?()
    XCTAssertEqual(messenger.sentMethods, ["returnToBuzz"])

    messenger.invoke("resetSession") { _ in }
    XCTAssertEqual(provider.resetCount, 1)

    coordinator.dispose()
  }

  @MainActor
  func testUnregisteredBuildFallsBackCleanlyWithoutCrashing() {
    let registry = NativeCompanionWorkspaceRegistry()
    let container = NativeCompanionWorkspaceContainerView(
      frame: CGRect(x: 0, y: 0, width: 390, height: 844),
      arguments: ["workspaceName": "Ops"],
      registry: registry,
      parentProvider: { nil },
      onReturnToBuzz: {}
    )
    XCTAssertNotNil(container.hostedController)
    container.teardown()
  }
}

@MainActor
private final class StubNativeCompanionWorkspaceProvider: NativeCompanionWorkspaceProvider {
  private(set) var makeCount = 0
  private(set) var visibilityEvents: [Bool] = []
  private(set) var resetCount = 0
  private(set) var lastReturnHandler: (@MainActor () -> Void)?
  var allowShake = true

  func makeViewController(
    arguments: [String: Any],
    onReturnToBuzz: @escaping @MainActor () -> Void
  ) -> UIViewController {
    makeCount += 1
    lastReturnHandler = onReturnToBuzz
    return UIViewController()
  }

  func setVisible(_ visible: Bool, for viewController: UIViewController) {
    visibilityEvents.append(visible)
  }

  func canSwapViaShake(for viewController: UIViewController) -> Bool {
    allowShake
  }

  func resetSession() {
    resetCount += 1
  }
}

private final class CompanionHostTestMessenger: NSObject, FlutterBinaryMessenger {
  private var handler: FlutterBinaryMessageHandler?
  private(set) var sentMethods: [String] = []

  func send(onChannel channel: String, message: Data?) {
    recordSent(message)
  }

  func send(onChannel channel: String, message: Data?, binaryReply callback: FlutterBinaryReply?) {
    recordSent(message)
    callback?(nil)
  }

  func setMessageHandlerOnChannel(
    _ channel: String,
    binaryMessageHandler handler: FlutterBinaryMessageHandler?
  ) -> FlutterBinaryMessengerConnection {
    self.handler = handler
    return 1
  }

  func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {
    handler = nil
  }

  func invoke(_ method: String, arguments: Any? = nil, reply: @escaping (Any?) -> Void) {
    let codec = FlutterStandardMethodCodec.sharedInstance()
    handler?(codec.encode(FlutterMethodCall(methodName: method, arguments: arguments))) {
      reply($0.flatMap { codec.decodeEnvelope($0) })
    }
  }

  private func recordSent(_ message: Data?) {
    guard let message else { return }
    let call = FlutterStandardMethodCodec.sharedInstance().decodeMethodCall(message)
    sentMethods.append(call.method)
  }
}
