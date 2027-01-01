#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR="$ROOT_DIR/.build/test-runner"
SDK="$(xcrun --show-sdk-path)"

cd "$ROOT_DIR"

if [[ "${MACPULSE_FORCE_SWIFTC_TESTS:-0}" != "1" ]] && xcrun --find xctest >/dev/null 2>&1; then
    swift test
    exit $?
fi

echo "→ Ejecutando suite unificada desde Tests/MacPulseTests con swiftc (sin XCTest)..."
rm -rf "$TEST_DIR"
mkdir -p "$TEST_DIR"

CORE_FILES=()
while IFS= read -r f; do CORE_FILES+=("$f"); done < <(find Sources/MacPulseCore -name '*.swift' | sort)

TEST_FILES=()
while IFS= read -r f; do TEST_FILES+=("$f"); done < <(find Tests/MacPulseTests -name '*.swift' | sort)

swiftc -Onone -wmo -enable-testing -swift-version 6 -target arm64-apple-macosx14.0 -sdk "$SDK" \
    -framework AppKit -framework SwiftUI -framework IOKit -framework Network -framework CoreWLAN -framework Security -framework UserNotifications -framework Carbon \
    -emit-module -emit-object -parse-as-library \
    -module-name MacPulseCore \
    -emit-module-path "$TEST_DIR/MacPulseCore.swiftmodule" \
    -o "$TEST_DIR/MacPulseCore.o" \
    "${CORE_FILES[@]}"

cat > "$TEST_DIR/XCTestShim.swift" <<'EOF'
@_exported import Foundation

public struct XCTSkip: Error, CustomStringConvertible, Sendable {
    public let message: String
    public var description: String { message }

    public init(_ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
        self.message = message()
    }
}

public final class XCTestExpectation: @unchecked Sendable {
    public let description: String
    private let lock = NSLock()
    private var fulfilled = false
    private let semaphore = DispatchSemaphore(value: 0)

    public init(description: String) {
        self.description = description
    }

    public func fulfill() {
        lock.lock()
        let shouldSignal = !fulfilled
        fulfilled = true
        lock.unlock()
        if shouldSignal {
            semaphore.signal()
        }
    }

    fileprivate func wait(until deadline: DispatchTime) -> Bool {
        lock.lock()
        let alreadyFulfilled = fulfilled
        lock.unlock()
        if alreadyFulfilled { return true }
        return semaphore.wait(timeout: deadline) == .success
    }
}

final class XCTestFailureTracker: @unchecked Sendable {
    static let shared = XCTestFailureTracker()

    private let lock = NSLock()
    private var currentTestFailures: [String] = []
    private var totalFailures = 0
    private var totalPassed = 0
    private var totalSkipped = 0

    func resetCurrentTest() {
        lock.lock()
        currentTestFailures.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    func recordFailure(_ message: String, file: StaticString, line: UInt) {
        let entry = "\(file):\(line): \(message)"
        lock.lock()
        currentTestFailures.append(entry)
        lock.unlock()
    }

    func finishCurrentTest(name: String, skippedMessage: String? = nil, thrownError: Error? = nil) -> Bool {
        lock.lock()
        if let skippedMessage {
            totalSkipped += 1
            currentTestFailures.removeAll(keepingCapacity: true)
            lock.unlock()
            print("  ↷ \(name) (omitido: \(skippedMessage))")
            return true
        }
        if let thrownError {
            currentTestFailures.append("error inesperado lanzado: \(thrownError)")
        }
        let failures = currentTestFailures
        currentTestFailures.removeAll(keepingCapacity: true)
        if failures.isEmpty {
            totalPassed += 1
            lock.unlock()
            print("  ✓ \(name)")
            return true
        } else {
            totalFailures += 1
            lock.unlock()
            fputs("  ✗ \(name)\n", stderr)
            for failure in failures {
                fputs("      \(failure)\n", stderr)
            }
            return false
        }
    }

    func summary() -> (passed: Int, skipped: Int, failed: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (totalPassed, totalSkipped, totalFailures)
    }
}

open class XCTestCase {
    public required init() {}
    open func setUp() {}
    open func tearDown() {}
    open func setUpWithError() throws {}
    open func tearDownWithError() throws {}

    public func expectation(description: String) -> XCTestExpectation {
        XCTestExpectation(description: description)
    }

    public func wait(
        for expectations: [XCTestExpectation],
        timeout seconds: TimeInterval,
        enforceOrder: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let deadline: DispatchTime = .now() + max(0, seconds)
        for expectation in expectations {
            if !expectation.wait(until: deadline) {
                XCTFail(
                    "Expectation timed out after \(seconds)s: \(expectation.description)",
                    file: file,
                    line: line
                )
            }
        }
    }

    public func fulfillment(
        of expectations: [XCTestExpectation],
        timeout seconds: TimeInterval,
        enforceOrder: Bool = false,
        isolation: isolated (any Actor)? = #isolation,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let deadline = Date().addingTimeInterval(max(0, seconds))
        for expectation in expectations {
            while !expectation.wait(until: .now()) {
                if Date() >= deadline {
                    XCTFail(
                        "Expectation timed out after \(seconds)s: \(expectation.description)",
                        file: file,
                        line: line
                    )
                    break
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }
}

public func XCTFail(_ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    let text = message()
    XCTestFailureTracker.shared.recordFailure(text.isEmpty ? "XCTFail" : text, file: file, line: line)
}

public func XCTAssertTrue(
    _ expression: @autoclosure () throws -> Bool,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        if try !expression() {
            let text = message()
            XCTestFailureTracker.shared.recordFailure(
                text.isEmpty ? "XCTAssertTrue failed" : text,
                file: file,
                line: line
            )
        }
    } catch {
        XCTestFailureTracker.shared.recordFailure("XCTAssertTrue threw error: \(error)", file: file, line: line)
    }
}

public func XCTAssertFalse(
    _ expression: @autoclosure () throws -> Bool,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        if try expression() {
            let text = message()
            XCTestFailureTracker.shared.recordFailure(
                text.isEmpty ? "XCTAssertFalse failed" : text,
                file: file,
                line: line
            )
        }
    } catch {
        XCTestFailureTracker.shared.recordFailure("XCTAssertFalse threw error: \(error)", file: file, line: line)
    }
}

public func XCTAssertNil(
    _ expression: @autoclosure () throws -> Any?,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        if let value = try expression() {
            let text = message()
            let detail = text.isEmpty ? "expected nil, got \(value)" : "\(text) (got \(value))"
            XCTestFailureTracker.shared.recordFailure(detail, file: file, line: line)
        }
    } catch {
        XCTestFailureTracker.shared.recordFailure("XCTAssertNil threw error: \(error)", file: file, line: line)
    }
}

public func XCTAssertNotNil(
    _ expression: @autoclosure () throws -> Any?,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        if try expression() == nil {
            let text = message()
            XCTestFailureTracker.shared.recordFailure(
                text.isEmpty ? "expected non-nil value" : text,
                file: file,
                line: line
            )
        }
    } catch {
        XCTestFailureTracker.shared.recordFailure("XCTAssertNotNil threw error: \(error)", file: file, line: line)
    }
}

public struct XCTUnwrapError: Error, CustomStringConvertible {
    public let description: String
}

public func XCTUnwrap<T>(
    _ expression: @autoclosure () throws -> T?,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) throws -> T {
    guard let value = try expression() else {
        let text = message()
        let detail = text.isEmpty ? "XCTUnwrap found nil" : text
        XCTestFailureTracker.shared.recordFailure(detail, file: file, line: line)
        throw XCTUnwrapError(description: detail)
    }
    return value
}

public func XCTAssertEqual<T: Equatable>(
    _ expression1: @autoclosure () throws -> T,
    _ expression2: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        let lhs = try expression1()
        let rhs = try expression2()
        if lhs != rhs {
            let text = message()
            let detail = text.isEmpty ? "(\(lhs)) != (\(rhs))" : "\(text) (got \(lhs), expected \(rhs))"
            XCTestFailureTracker.shared.recordFailure(detail, file: file, line: line)
        }
    } catch {
        XCTestFailureTracker.shared.recordFailure("XCTAssertEqual threw error: \(error)", file: file, line: line)
    }
}

public func XCTAssertEqual<T: FloatingPoint>(
    _ expression1: @autoclosure () throws -> T,
    _ expression2: @autoclosure () throws -> T,
    accuracy: T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        let lhs = try expression1()
        let rhs = try expression2()
        if lhs.isNaN || rhs.isNaN || abs(lhs - rhs) > accuracy {
            let text = message()
            let detail = text.isEmpty
                ? "(\(lhs)) != (\(rhs)) +/- (\(accuracy))"
                : "\(text) (got \(lhs), expected \(rhs) +/- \(accuracy))"
            XCTestFailureTracker.shared.recordFailure(detail, file: file, line: line)
        }
    } catch {
        XCTestFailureTracker.shared.recordFailure("XCTAssertEqual threw error: \(error)", file: file, line: line)
    }
}

public func XCTAssertNotEqual<T: Equatable>(
    _ expression1: @autoclosure () throws -> T,
    _ expression2: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        let lhs = try expression1()
        let rhs = try expression2()
        if lhs == rhs {
            let text = message()
            let detail = text.isEmpty ? "(\(lhs)) == (\(rhs))" : text
            XCTestFailureTracker.shared.recordFailure(detail, file: file, line: line)
        }
    } catch {
        XCTestFailureTracker.shared.recordFailure("XCTAssertNotEqual threw error: \(error)", file: file, line: line)
    }
}

public func XCTAssertGreaterThan<T: Comparable>(
    _ expression1: @autoclosure () throws -> T,
    _ expression2: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        let lhs = try expression1()
        let rhs = try expression2()
        if !(lhs > rhs) {
            let text = message()
            let detail = text.isEmpty ? "(\(lhs)) is not > (\(rhs))" : "\(text) (got \(lhs), rhs \(rhs))"
            XCTestFailureTracker.shared.recordFailure(detail, file: file, line: line)
        }
    } catch {
        XCTestFailureTracker.shared.recordFailure("XCTAssertGreaterThan threw error: \(error)", file: file, line: line)
    }
}

public func XCTAssertGreaterThanOrEqual<T: Comparable>(
    _ expression1: @autoclosure () throws -> T,
    _ expression2: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        let lhs = try expression1()
        let rhs = try expression2()
        if !(lhs >= rhs) {
            let text = message()
            let detail = text.isEmpty ? "(\(lhs)) is not >= (\(rhs))" : "\(text) (got \(lhs), rhs \(rhs))"
            XCTestFailureTracker.shared.recordFailure(detail, file: file, line: line)
        }
    } catch {
        XCTestFailureTracker.shared.recordFailure("XCTAssertGreaterThanOrEqual threw error: \(error)", file: file, line: line)
    }
}

public func XCTAssertLessThan<T: Comparable>(
    _ expression1: @autoclosure () throws -> T,
    _ expression2: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        let lhs = try expression1()
        let rhs = try expression2()
        if !(lhs < rhs) {
            let text = message()
            let detail = text.isEmpty ? "(\(lhs)) is not < (\(rhs))" : "\(text) (got \(lhs), rhs \(rhs))"
            XCTestFailureTracker.shared.recordFailure(detail, file: file, line: line)
        }
    } catch {
        XCTestFailureTracker.shared.recordFailure("XCTAssertLessThan threw error: \(error)", file: file, line: line)
    }
}

public func XCTAssertLessThanOrEqual<T: Comparable>(
    _ expression1: @autoclosure () throws -> T,
    _ expression2: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        let lhs = try expression1()
        let rhs = try expression2()
        if !(lhs <= rhs) {
            let text = message()
            let detail = text.isEmpty ? "(\(lhs)) is not <= (\(rhs))" : "\(text) (got \(lhs), rhs \(rhs))"
            XCTestFailureTracker.shared.recordFailure(detail, file: file, line: line)
        }
    } catch {
        XCTestFailureTracker.shared.recordFailure("XCTAssertLessThanOrEqual threw error: \(error)", file: file, line: line)
    }
}

public func XCTAssertThrowsError<T>(
    _ expression: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line,
    _ errorHandler: (Error) -> Void = { _ in }
) {
    do {
        _ = try expression()
        let text = message()
        XCTestFailureTracker.shared.recordFailure(
            text.isEmpty ? "expected expression to throw an error" : text,
            file: file,
            line: line
        )
    } catch {
        errorHandler(error)
    }
}

public func XCTAssertNoThrow<T>(
    _ expression: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        _ = try expression()
    } catch {
        let text = message()
        let detail = text.isEmpty ? "unexpected error thrown: \(error)" : "\(text) (error: \(error))"
        XCTestFailureTracker.shared.recordFailure(detail, file: file, line: line)
    }
}

public func _runCLITest(
    _ name: String,
    isolation: isolated (any Actor)? = #isolation,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ body: () async throws -> Void
) async {
    XCTestFailureTracker.shared.resetCurrentTest()
    do {
        try await body()
        _ = XCTestFailureTracker.shared.finishCurrentTest(name: name)
    } catch let skip as XCTSkip {
        _ = XCTestFailureTracker.shared.finishCurrentTest(name: name, skippedMessage: skip.message)
    } catch {
        _ = XCTestFailureTracker.shared.finishCurrentTest(name: name, thrownError: error)
    }
}

public func _finishCLITestRun() -> Never {
    let stats = XCTestFailureTracker.shared.summary()
    if stats.failed == 0 {
        print("\n✅ \(stats.passed) pruebas pasaron (\(stats.skipped) omitidas, 0 fallaron).")
        exit(0)
    } else {
        fputs("\n❌ \(stats.failed) pruebas fallaron (\(stats.passed) pasaron, \(stats.skipped) omitidas).\n", stderr)
        exit(1)
    }
}
EOF

swiftc -Onone -swift-version 6 -target arm64-apple-macosx14.0 -sdk "$SDK" \
    -emit-module -emit-object -parse-as-library \
    -module-name XCTest \
    -emit-module-path "$TEST_DIR/XCTest.swiftmodule" \
    -o "$TEST_DIR/XCTest.o" \
    "$TEST_DIR/XCTestShim.swift"

/usr/bin/perl -e '
use strict;
use warnings;

my @files = @ARGV;
my @suites;

for my $file (@files) {
    open my $fh, "<", $file or die "Cannot open $file: $!";
    my @lines = <$fh>;
    close $fh;

    my $current_class = undef;
    my @pending_attrs = ();
    my @methods = ();

    my $flush_suite = sub {
        if (defined $current_class && @methods) {
            push @suites, { class => $current_class, methods => [@methods] };
        }
        $current_class = undef;
        @methods = ();
        @pending_attrs = ();
    };

    for my $line (@lines) {
        if ($line =~ /^\s*(?:final\s+)?class\s+(\w+)\s*:\s*XCTestCase\b/) {
            $flush_suite->();
            $current_class = $1;
            next;
        }
        next unless defined $current_class;

        if ($line =~ /^\s*(\@[A-Za-z_]\w*(?:\([^)]*\))?)\s*$/) {
            push @pending_attrs, $1;
            next;
        }

        if ($line =~ /^\s*func\s+(test\w+)\s*\(\s*\)\s*(async)?\s*(throws)?/) {
            my $name = $1;
            my $is_async = defined $2 ? 1 : 0;
            my $is_throws = defined $3 ? 1 : 0;
            my $is_main_actor = grep { /^\@MainActor\b/ } @pending_attrs;
            push @methods, {
                name => $name,
                async => $is_async,
                throws => $is_throws,
                main_actor => $is_main_actor,
            };
            @pending_attrs = ();
            next;
        }

        if ($line =~ /\S/ && $line !~ /^\s*\/\//) {
            @pending_attrs = ();
        }
    }
    $flush_suite->();
}

print "import Foundation\n";
print "import XCTest\n\n";
print "\@main\n";
print "struct MacPulseCLITestRunner {\n";
print "    static func main() async {\n";
for my $suite (@suites) {
    my $cls = $suite->{class};
    print "        print(\"Suite: $cls\")\n";
    for my $m (@{ $suite->{methods} }) {
        my $name = $m->{name};
        my $call = "";
        if ($m->{main_actor}) {
            my $inner = ($m->{throws} ? "try " : "") . ($m->{async} ? "await " : "") . "instance.$name()";
            if ($m->{async}) {
                $call = "try await { \@MainActor in let instance = $cls(); instance.setUp(); try instance.setUpWithError(); defer { try? instance.tearDownWithError(); instance.tearDown() }; $inner }()";
            } else {
                $call = "try await MainActor.run { let instance = $cls(); instance.setUp(); try instance.setUpWithError(); defer { try? instance.tearDownWithError(); instance.tearDown() }; $inner }";
            }
        } else {
            my $inner = ($m->{throws} ? "try " : "") . ($m->{async} ? "await " : "") . "instance.$name()";
            $call = "let instance = $cls(); instance.setUp(); try instance.setUpWithError(); defer { try? instance.tearDownWithError(); instance.tearDown() }; $inner";
        }
        print "        await _runCLITest(\"$cls.$name\") {\n";
        print "            $call\n";
        print "        }\n";
    }
}
print "        _finishCLITestRun()\n";
print "    }\n";
print "}\n";
' "${TEST_FILES[@]}" > "$TEST_DIR/GeneratedTestMain.swift"

swiftc -Onone -swift-version 6 -target arm64-apple-macosx14.0 -sdk "$SDK" \
    -I "$TEST_DIR" \
    -framework AppKit -framework SwiftUI -framework IOKit -framework Network -framework CoreWLAN -framework Security -framework UserNotifications -framework Carbon \
    -parse-as-library \
    "$TEST_DIR/MacPulseCore.o" \
    "$TEST_DIR/XCTest.o" \
    "${TEST_FILES[@]}" \
    "$TEST_DIR/GeneratedTestMain.swift" \
    -o "$TEST_DIR/MacPulseTestRunner"

"$TEST_DIR/MacPulseTestRunner"
