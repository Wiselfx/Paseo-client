import Testing
@testable import PaseoUI

/// The sidebar's project filter is stored as a JSON array of project ids and resolved at read
/// time, like upstream `resolveActiveProjectFilters`. A selection naming no visible project is
/// inert rather than blanking the sidebar, so a filter belonging to a host that is away comes
/// back with that host.
struct SidebarProjectFilterTests {
    @Test func emptyStorageMeansAllProjects() {
        #expect(PaseoSidebar.decodeProjectFilterIds("") == Set<String>())
        #expect(PaseoSidebar.decodeProjectFilterIds("   ") == Set<String>())
    }

    @Test func singleRawIdStillParses() {
        #expect(PaseoSidebar.decodeProjectFilterIds("alpha") == Set(["alpha"]))
    }

    @Test func jsonArrayParsesAndDropsBlankIds() {
        #expect(
            PaseoSidebar.decodeProjectFilterIds("[\"alpha\",\"\",\"beta\"]")
                == Set(["alpha", "beta"]))
    }

    @Test func resolvesOnlyVisibleProjects() {
        let available: Set<String> = ["alpha", "beta"]
        #expect(
            PaseoSidebar.resolveProjectFilterIds("[\"alpha\",\"gone\"]", available: available)
                == Set(["alpha"]))
        #expect(
            PaseoSidebar.resolveProjectFilterIds("[\"alpha\",\"beta\"]", available: available)
                == Set(["alpha", "beta"]))
    }

    @Test func filterWithNoVisibleProjectGoesInert() {
        #expect(
            PaseoSidebar.resolveProjectFilterIds(
                "[\"gone\"]", available: ["alpha", "beta"]) == Set<String>())
        #expect(PaseoSidebar.resolveProjectFilterIds("[\"gone\"]", available: []) == Set<String>())
    }

    @Test func encodeRoundTrips() {
        let ids: Set<String> = ["beta", "alpha"]
        let raw = PaseoSidebar.encodeProjectFilterIds(ids)
        #expect(PaseoSidebar.decodeProjectFilterIds(raw) == ids)
        #expect(PaseoSidebar.encodeProjectFilterIds([]) == "")
    }
}
