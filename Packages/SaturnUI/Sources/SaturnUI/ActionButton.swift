import SwiftUI

@MainActor
public protocol ActionTracker: AnyObject, Sendable {
    var pendingActions: Set<String> { get }
}

@MainActor
public final class FixedActionTracker: ActionTracker {
    public let pendingActions: Set<String>

    public init(pending: Set<String>) {
        pendingActions = pending
    }
}

extension EnvironmentValues {
    @Entry public var actionTracker: (any ActionTracker)? = nil
}

extension View {
    public func actionTracker(_ tracker: (any ActionTracker)?) -> some View {
        environment(\.actionTracker, tracker)
    }
}

public struct ActionButton<Label: View>: View {
    @Environment(\.actionTracker) private var tracker
    private let key: String
    private let blockingPrefixes: [String]
    private let role: ButtonRole?
    private let action: () -> Void
    private let label: Label

    public init(key: String, blockedBy blockingPrefixes: [String] = [], role: ButtonRole? = nil, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.key = key
        self.blockingPrefixes = blockingPrefixes
        self.role = role
        self.action = action
        self.label = label()
    }

    public var body: some View {
        let (isPending, isBlocked) = Self.state(key: key, blockingPrefixes: blockingPrefixes, pending: tracker?.pendingActions ?? [])
        Button(role: role) {
            guard !isBlocked else { return }
            action()
        } label: {
            HStack(spacing: 6) {
                if isPending { PendingSpinner() }
                label
            }
            .opacity(isBlocked && !isPending ? 0.5 : 1)
        }
        .disabled(isBlocked)
        .accessibilityValue(isPending ? Text("In progress") : Text(""))
    }

    static func state(key: String, blockingPrefixes: [String], pending: Set<String>) -> (isPending: Bool, isBlocked: Bool) {
        let isPending = pending.contains(key)
        let isBlocked = isPending || pending.contains { action in blockingPrefixes.contains { action.hasPrefix($0) } }
        return (isPending, isBlocked)
    }
}

public struct PendingSpinner: View {
    public init() {}

    public var body: some View {
        Image(systemName: "progress.indicator")
            .symbolEffect(.variableColor.iterative, options: .repeating)
            .accessibilityLabel("In progress")
    }
}

extension ActionButton where Label == Text {
    public init(_ title: String, key: String, blockedBy blockingPrefixes: [String] = [], role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(key: key, blockedBy: blockingPrefixes, role: role, action: action) { Text(title) }
    }
}
