import XCTest
@testable import Frame

final class SearchGlowTests: XCTestCase {
    /// A dark red on paper is a light red: the hue kept, the darkness
    /// lifted; in the dark it stays dim.
    func testAGlowKeepsItsHueAndIsLightOnPaper() {
        let red = SIMD3<Double>(0.4, 0.1, 0.05)
        let light = SearchGlow.Patch.toned(red, saturation: 1.35, floor: 0.72, keep: 0.28)
        XCTAssertGreaterThan(light.x, 0.8)
        XCTAssertGreaterThan(light.x, light.y)
        XCTAssertGreaterThan(light.y, light.z)
        let dark = SearchGlow.Patch.toned(red, saturation: 1.2, floor: 0.14, keep: 0.5)
        XCTAssertLessThan(dark.x, 0.4)
        // A grey stays a grey.
        let grey = SearchGlow.Patch.toned(SIMD3(repeating: 0.5), saturation: 1.35, floor: 0.72, keep: 0.28)
        XCTAssertEqual(grey.x, grey.z, accuracy: 0.0001)
    }

    /// Only the work's edges glow: a work with a blue edge round a red
    /// middle glows blue, also where its middle was; the glow fades out
    /// before the patch's own edge.
    func testOnlyTheEdgesGlow() throws {
        let side = 32
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        for y in 0 ..< side {
            for x in 0 ..< side {
                let edge = x < 3 || y < 3 || x >= side - 3 || y >= side - 3
                let i = (y * side + x) * 4
                bytes[i] = edge ? 20 : 230
                bytes[i + 1] = 40
                bytes[i + 2] = edge ? 200 : 20
                bytes[i + 3] = 255
            }
        }
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        let source = try XCTUnwrap(CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                                           bytesPerRow: side * 4, space: space,
                                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                           provider: provider, decode: nil, shouldInterpolate: false,
                                           intent: .defaultIntent))
        let patch = try XCTUnwrap(SearchGlow.Patch.make(of: source))
        let image = patch.dark
        XCTAssertEqual(image.width, SearchGlow.Patch.side * 3)
        let data = try XCTUnwrap(image.dataProvider?.data) as Data
        func pixel(_ x: Int, _ y: Int) -> [UInt8] {
            let i = y * image.bytesPerRow + x * 4
            return [data[i], data[i + 1], data[i + 2], data[i + 3]]
        }
        let middle = pixel(image.width / 2, image.height / 2)
        XCTAssertGreaterThan(middle[2], middle[0], "the middle glows with the edge's blue")
        XCTAssertEqual(pixel(0, 0)[3], 0, "gone before the patch's corner")
        XCTAssertEqual(middle[3], 255)
    }
}
