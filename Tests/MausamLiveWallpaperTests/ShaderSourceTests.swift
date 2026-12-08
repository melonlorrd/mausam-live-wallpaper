import Testing
@testable import MausamLiveWallpaper

@Suite struct ShaderSourceTests {
    @Test func inlinesCommonWithLineDirectives() {
        let source = "// header\n#include \"Common.h\"\nkernel void k() {}"
        let result = ShaderSource.inliningCommon(source, fileName: "K.metal", common: "float helper();")
        #expect(result == """
        // header
        #line 1 "Common.h"
        float helper();
        #line 3 "K.metal"
        kernel void k() {}
        """)
    }

    @Test func leavesOtherIncludesAlone() {
        let source = "#include <metal_stdlib>\n#include \"Other.h\""
        #expect(ShaderSource.inliningCommon(source, fileName: "A.metal", common: "x") == source)
    }

    @Test func toleratesIndentedInclude() {
        let result = ShaderSource.inliningCommon("  #include \"Common.h\"  ", fileName: "A.metal", common: "x")
        #expect(result.contains("\nx\n"))
    }
}
