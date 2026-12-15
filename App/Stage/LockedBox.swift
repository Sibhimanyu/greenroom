//
//  LockedBox.swift
//  Greenroom
//
//  One value behind a lock, for a value set on one thread and read on another (studio-recording R103).
//
//  Read and replace with `load()` and `store(_:)`. Use `withLock` only to change a value in place (a count, a flag).
//  Never use `withLock` to read a function: the box is generic, so a function goes through `withLock`'s `inout`
//  wrapped for the caller and is written back wrapped again, one layer more on every call. The screen sound read its
//  handler that way about 50 times a second; after minutes the handler was thousands of wrappers deep and calling or
//  freeing it overflowed the stack (three crashes, 2026-12-14 and 15). `load()` copies the value out and writes nothing.
//  Foundation only.
//
import Foundation

final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    /// R103: a box holding a function must never go through `withLock` (scripts/check-locked-reads.py checks the code;
    /// this stops a debug run at the first such call instead of letting the function grow).
    private let holdsFunction: Bool

    init(_ value: T) {
        self.value = value
        holdsFunction = "\(T.self)".contains("->")
    }

    /// The value now. Writes nothing back: safe for functions.
    func load() -> T {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    /// Replaces the value.
    func store(_ newValue: T) {
        lock.lock(); defer { lock.unlock() }
        value = newValue
    }

    /// Changes the value in place under the lock. Not for functions (see the file note): use `load` / `store`.
    func withLock<R>(_ body: (inout T) -> R) -> R {
        assert(!holdsFunction, "LockedBox<\(T.self)> holds a function: use load()/store(_:), never withLock (R103)")
        lock.lock(); defer { lock.unlock() }
        return body(&value)
    }
}
