import SwiftUI
import Combine

/// Local view state without the `@State` macro (this toolchain ships no
/// SwiftUIMacros plugin): a tiny ObservableObject box used through @StateObject.
public final class UIBox<T>: ObservableObject {
    @Published public var value: T

    public init(_ value: T) {
        self.value = value
    }

    public var binding: Binding<T> {
        Binding(get: { self.value }, set: { self.value = $0 })
    }
}
