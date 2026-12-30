import XCTest
@testable import CoreographyDrivers

final class SymbolCacheDecoderTests: XCTestCase {
    /// `symbolscache status` on macOS 27, whose cache file held 39,030,013,952 bytes.
    private static let status = """
        Target Status
            version:           1
            uptime:            754 secs
            max entries:       16384
            used entries:      7979
            bytes total:       36.35 GB
        """

    func testTheSizeIsReadInTheToolsBinaryUnits() throws {
        let bytes = try XCTUnwrap(SymbolCacheDecoder.bytes(Self.status))
        XCTAssertEqual(Double(bytes), 39_030_013_952, accuracy: 0.005 * 1024 * 1024 * 1024, "right to the tool's two decimals")
        XCTAssertEqual(SymbolCacheDecoder.bytes("bytes total:       16.00 KB"), 16_384)
        XCTAssertEqual(SymbolCacheDecoder.bytes("bytes total:       0.00 B"), 0)
    }

    func testAnUnknownAnswerIsNoSize() {
        for answer in ["", "bytes total:", "bytes total: lots", "bytes total: 3.00 XB", "used entries: 12"] {
            XCTAssertNil(SymbolCacheDecoder.bytes(answer), answer)
        }
    }
}
