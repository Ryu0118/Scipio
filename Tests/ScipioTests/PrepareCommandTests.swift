import ArgumentParser
import Testing
@testable import scipio

@Suite
struct PrepareCommandTests {
    @Test
    func experimentalSkipResolveIsDisabledByDefault() throws {
        #expect(try Scipio.Prepare.parse([]).experimentalSkipResolve == false)
    }

    @Test(arguments: ["project", "local"])
    func experimentalSkipResolveIsParsable(policy: String) throws {
        let command = try Scipio.Prepare.parse(["--experimental-skip-resolve", "--resolved-packages-cache-policy", policy])
        #expect(command.experimentalSkipResolve)
    }

    @Test
    func experimentalSkipResolveRequiresResolvedPackagesCache() {
        #expect(throws: (any Error).self) {
            try Scipio.Prepare.parse(["--experimental-skip-resolve"])
        }
    }
}
