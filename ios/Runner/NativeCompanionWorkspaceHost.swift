import Flutter
import UIKit
#if canImport(CompanionWorkspaceNativePlugin)
import CompanionWorkspaceNativePlugin
#endif

/// Generic native host interface for an optional build-linked companion
/// workspace (for example a SwiftUI `UIHostingController` tree) embedded inside
/// Buzz Mobile's Flutter shell.
///
/// Downstream distributions link a local Swift package exposing module
/// `CompanionWorkspaceNativePlugin` with `CompanionWorkspaceNativeHost`, or
/// register a provider directly in tests via `NativeCompanionWorkspaceRegistry`.
@MainActor
protocol NativeCompanionWorkspaceProvider: AnyObject {
  func makeViewController(
    arguments: [String: Any],
    onReturnToBuzz: @escaping @MainActor () -> Void
  ) -> UIViewController

  func setVisible(_ visible: Bool, for viewController: UIViewController)

  func canSwapViaShake(for viewController: UIViewController) -> Bool

  func resetSession()
}

extension NativeCompanionWorkspaceProvider {
  func canSwapViaShake(for viewController: UIViewController) -> Bool { true }
}

#if canImport(CompanionWorkspaceNativePlugin)
@MainActor
private final class LinkedCompanionWorkspaceProvider: NativeCompanionWorkspaceProvider {
  func makeViewController(
    arguments: [String: Any],
    onReturnToBuzz: @escaping @MainActor () -> Void
  ) -> UIViewController {
    CompanionWorkspaceNativeHost.makeViewController(
      arguments: arguments,
      onReturnToBuzz: onReturnToBuzz
    )
  }

  func setVisible(_ visible: Bool, for viewController: UIViewController) {
    CompanionWorkspaceNativeHost.setVisible(visible, viewController: viewController)
  }

  func canSwapViaShake(for viewController: UIViewController) -> Bool {
    CompanionWorkspaceNativeHost.canSwapViaShake(viewController: viewController)
  }

  func resetSession() {
    CompanionWorkspaceNativeHost.resetSession()
  }
}
#endif

/// Process-wide registry for the optional native companion workspace provider.
@MainActor
final class NativeCompanionWorkspaceRegistry {
  static let shared = NativeCompanionWorkspaceRegistry()

  private var overrideProvider: NativeCompanionWorkspaceProvider?
  #if canImport(CompanionWorkspaceNativePlugin)
  private lazy var linkedProvider: NativeCompanionWorkspaceProvider = LinkedCompanionWorkspaceProvider()
  #endif

  func register(_ provider: NativeCompanionWorkspaceProvider) {
    overrideProvider = provider
  }

  func clearOverride() {
    overrideProvider = nil
  }

  func resolveProvider() -> NativeCompanionWorkspaceProvider? {
    if let overrideProvider { return overrideProvider }
    #if canImport(CompanionWorkspaceNativePlugin)
    return linkedProvider
    #else
    return nil
    #endif
  }
}

/// Bridges Flutter lifecycle commands (`setVisible`, `resetSession`) and
/// native-to-Flutter `returnToBuzz` callbacks for hosted companion workspace
/// platform views.
@MainActor
final class NativeCompanionWorkspaceCoordinator {
  static let viewType = "buzz/native_companion_workspace"
  static let channelName = "buzz/native_companion_workspace"

  private let channel: FlutterMethodChannel
  private let registry: NativeCompanionWorkspaceRegistry
  private let parentProvider: () -> UIViewController?
  private let containers = NSHashTable<NativeCompanionWorkspaceContainerView>.weakObjects()
  private var isVisible = false

  init(
    messenger: FlutterBinaryMessenger,
    registry: NativeCompanionWorkspaceRegistry = .shared,
    parentProvider: @escaping () -> UIViewController?
  ) {
    self.channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    self.registry = registry
    self.parentProvider = parentProvider
    channel.setMethodCallHandler { [weak self] call, result in
      if Thread.isMainThread {
        MainActor.assumeIsolated {
          self?.handleMethodCall(call, result: result)
        }
      } else {
        DispatchQueue.main.async {
          MainActor.assumeIsolated {
            self?.handleMethodCall(call, result: result)
          }
        }
      }
    }
  }

  func makePlatformViewFactory() -> FlutterPlatformViewFactory {
    NativeCompanionWorkspaceViewFactory(coordinator: self)
  }

  func dispose() {
    channel.setMethodCallHandler(nil)
    for container in containers.allObjects {
      container.teardown()
    }
    containers.removeAllObjects()
  }

  func requestReturnToBuzz() {
    channel.invokeMethod("returnToBuzz", arguments: nil)
  }

  var allowsShakeSwap: Bool {
    guard isVisible else { return true }
    for container in containers.allObjects {
      if !container.allowsShakeSwap {
        return false
      }
    }
    return true
  }

  func makeContainer(frame: CGRect, arguments: [String: Any]) -> NativeCompanionWorkspaceContainerView {
    let container = NativeCompanionWorkspaceContainerView(
      frame: frame,
      arguments: arguments,
      registry: registry,
      parentProvider: parentProvider,
      onReturnToBuzz: { [weak self] in
        self?.requestReturnToBuzz()
      }
    )
    containers.add(container)
    if isVisible {
      container.notifyVisibility(true)
    }
    return container
  }

  private func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "setVisible":
      let visible = call.arguments as? Bool ?? false
      isVisible = visible
      for container in containers.allObjects {
        container.notifyVisibility(visible)
      }
      result(nil)
    case "resetSession":
      isVisible = false
      for container in containers.allObjects {
        container.resetHostedController()
      }
      registry.resolveProvider()?.resetSession()
      result(nil)
    case "isProviderRegistered":
      result(registry.resolveProvider() != nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

final class NativeCompanionWorkspaceViewFactory: NSObject, FlutterPlatformViewFactory {
  private weak var coordinator: NativeCompanionWorkspaceCoordinator?

  init(coordinator: NativeCompanionWorkspaceCoordinator) {
    self.coordinator = coordinator
    super.init()
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    let parsedArgs = args as? [String: Any] ?? [:]
    let view = MainActor.assumeIsolated {
      coordinator?.makeContainer(frame: frame, arguments: parsedArgs)
        ?? NativeCompanionWorkspaceContainerView(
          frame: frame,
          arguments: parsedArgs,
          registry: .shared,
          parentProvider: { nil },
          onReturnToBuzz: {}
        )
    }
    return NativeCompanionWorkspacePlatformView(container: view)
  }
}

private final class NativeCompanionWorkspacePlatformView: NSObject, FlutterPlatformView {
  private let container: NativeCompanionWorkspaceContainerView

  init(container: NativeCompanionWorkspaceContainerView) {
    self.container = container
    super.init()
  }

  func view() -> UIView { container }
}

/// Hosts a single native `UIViewController` (typically a SwiftUI
/// `UIHostingController`) with proper UIKit child-controller containment.
///
/// When Flutter moves the companion workspace offstage, UIKit removes this
/// container from the window (`window == nil`). The container detaches child
/// containment cleanly while retaining the hosted controller so navigation
/// stacks, tab selections, and in-memory state survive Buzz/companion swaps.
@MainActor
final class NativeCompanionWorkspaceContainerView: UIView {
  private let arguments: [String: Any]
  private let registry: NativeCompanionWorkspaceRegistry
  private let parentProvider: () -> UIViewController?
  private let onReturnToBuzz: @MainActor () -> Void
  private(set) var hostedController: UIViewController?
  private var hostedProvider: NativeCompanionWorkspaceProvider?
  private var lastVisibility: Bool?

  init(
    frame: CGRect,
    arguments: [String: Any],
    registry: NativeCompanionWorkspaceRegistry,
    parentProvider: @escaping () -> UIViewController?,
    onReturnToBuzz: @escaping @MainActor () -> Void
  ) {
    self.arguments = arguments
    self.registry = registry
    self.parentProvider = parentProvider
    self.onReturnToBuzz = onReturnToBuzz
    super.init(frame: frame)
    backgroundColor = .clear
    ensureHostedController()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window == nil {
      detachChildContainmentOnly()
    } else {
      ensureHostedController()
      attachChildContainmentIfNeeded()
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    hostedController?.view.frame = bounds
  }

  func notifyVisibility(_ visible: Bool) {
    lastVisibility = visible
    guard let hostedController else { return }
    hostedProvider?.setVisible(visible, for: hostedController)
  }

  var allowsShakeSwap: Bool {
    guard let hostedController else { return true }
    if hostedController.presentedViewController != nil { return false }
    return hostedProvider?.canSwapViaShake(for: hostedController) ?? true
  }

  func resetHostedController() {
    teardown()
    lastVisibility = nil
    if window != nil {
      ensureHostedController()
      attachChildContainmentIfNeeded()
    }
  }

  func teardown() {
    guard let controller = hostedController else { return }
    if controller.parent != nil {
      controller.willMove(toParent: nil)
    }
    if controller.viewIfLoaded?.superview === self {
      controller.viewIfLoaded?.removeFromSuperview()
    }
    if controller.parent != nil {
      controller.removeFromParent()
    }
    hostedController = nil
    hostedProvider = nil
  }

  private func ensureHostedController() {
    guard hostedController == nil else { return }
    let controller: UIViewController
    if let provider = registry.resolveProvider() {
      hostedProvider = provider
      controller = provider.makeViewController(
        arguments: arguments,
        onReturnToBuzz: onReturnToBuzz
      )
    } else {
      hostedProvider = nil
      let workspaceName = (arguments["workspaceName"] as? String)
        .flatMap { $0.isEmpty ? nil : $0 } ?? "Workspace"
      controller = NativeCompanionWorkspaceFallbackViewController(
        workspaceName: workspaceName,
        onReturnToBuzz: onReturnToBuzz
      )
    }
    hostedController = controller
    mountHostedView(controller)
    if let lastVisibility {
      hostedProvider?.setVisible(lastVisibility, for: controller)
    }
  }

  private func mountHostedView(_ controller: UIViewController) {
    let hostedView = controller.view!
    if hostedView.superview !== self {
      hostedView.translatesAutoresizingMaskIntoConstraints = true
      hostedView.frame = bounds
      hostedView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      addSubview(hostedView)
    }
  }

  private func attachChildContainmentIfNeeded() {
    guard let controller = hostedController else { return }
    mountHostedView(controller)
    guard let parent = resolveParentViewController() else { return }
    if controller.parent === parent { return }
    if controller.parent != nil {
      controller.willMove(toParent: nil)
      controller.removeFromParent()
    }
    parent.addChild(controller)
    controller.didMove(toParent: parent)
    setNeedsLayout()
  }

  private func detachChildContainmentOnly() {
    guard let controller = hostedController, controller.parent != nil else { return }
    controller.willMove(toParent: nil)
    controller.removeFromParent()
  }

  private func resolveParentViewController() -> UIViewController? {
    var responder: UIResponder? = self
    while let current = responder {
      if let viewController = current as? UIViewController {
        return viewController
      }
      responder = current.next
    }
    return parentProvider()
  }
}

@MainActor
private final class NativeCompanionWorkspaceFallbackViewController: UIViewController {
  private let workspaceName: String
  private let onReturnToBuzz: @MainActor () -> Void

  init(workspaceName: String, onReturnToBuzz: @escaping @MainActor () -> Void) {
    self.workspaceName = workspaceName
    self.onReturnToBuzz = onReturnToBuzz
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground

    let titleLabel = UILabel()
    titleLabel.text = "\(workspaceName) host not linked"
    titleLabel.font = .preferredFont(forTextStyle: .headline)
    titleLabel.adjustsFontForContentSizeCategory = true
    titleLabel.numberOfLines = 0
    titleLabel.textAlignment = .center

    let bodyLabel = UILabel()
    bodyLabel.text = "No native companion workspace provider is linked into this build."
    bodyLabel.font = .preferredFont(forTextStyle: .body)
    bodyLabel.textColor = .secondaryLabel
    bodyLabel.adjustsFontForContentSizeCategory = true
    bodyLabel.numberOfLines = 0
    bodyLabel.textAlignment = .center

    var config = UIButton.Configuration.tinted()
    config.title = "Back to Buzz"
    let backButton = UIButton(
      configuration: config,
      primaryAction: UIAction { [weak self] _ in
        self?.onReturnToBuzz()
      }
    )

    let stack = UIStackView(arrangedSubviews: [titleLabel, bodyLabel, backButton])
    stack.axis = .vertical
    stack.spacing = 12
    stack.alignment = .center
    stack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(stack)

    NSLayoutConstraint.activate([
      stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
      stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
    ])
  }
}
