import Foundation
@testable import App
import Testing
import OmFileFormat

@Suite struct IconHhlTests {
    /// `readColumnFromStaticFile` matches the layout `convertHhlHeights` writes:
    /// `[ny, nx, nlev]`, level last, `index = (y*nx + x) * nlev + lev`.
    /// Native ICON grids are `ny = 1`.
    @Test func readColumnFromStatic3D() async throws {
        let ny = 1, nx = 5, nlev = 4
        var data = [Float](repeating: .nan, count: ny * nx * nlev)
        for y in 0..<ny {
            for x in 0..<nx {
                let sp = y * nx + x
                for lev in 0..<nlev {
                    data[sp * nlev + lev] = Float(lev * 1000 + sp)
                }
            }
        }

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("test_hhl_native.om").path
        try FileManager.default.removeItemIfExists(at: file)
        defer { try? FileManager.default.removeItem(atPath: file) }
        try data.writeOmFile(file: file, dimensions: [ny, nx, nlev], chunks: [ny, nx, nlev], compression: .pfor_delta2d, scalefactor: 1)

        let reader = try await OmFileReader(file: file).expectArray(of: Float.self)
        let grid = RegularGrid(nx: nx, ny: ny, latMin: 0, lonMin: 0, dx: 1, dy: 1)

        let column = try await grid.readColumnFromStaticFile(gridpoint: 3, file: reader)
        #expect(column == [3, 1003, 2003, 3003])
        let corner = try await grid.readColumnFromStaticFile(gridpoint: 0, file: reader)
        #expect(corner == [0, 1000, 2000, 3000])
        let last = try await grid.readColumnFromStaticFile(gridpoint: 4, file: reader)
        #expect(last == [4, 1004, 2004, 3004])
    }

    /// Full-level height is the mean of the enclosing half levels. AGL is measured from the
    /// last half level, which is HSURF, not from the sea-masked elevation file.
    @Test func hhlColumnHeights() {
        let halfAsl: [Float] = [22000, 19402, 18013, 531]
        #expect(IconHhlColumn.fullLevelASL(halfAsl, fullLevel: 1) == Float(20701))
        #expect(IconHhlColumn.fullLevelASL(halfAsl, fullLevel: 3) == Float(9272))
        #expect(IconHhlColumn.fullLevelASL(halfAsl, fullLevel: 4) == nil)
        #expect(IconHhlColumn.fullLevelASL(halfAsl, fullLevel: 0) == nil)

        let lowestFull = IconHhlColumn.fullLevelASL(halfAsl, fullLevel: 3)
        #expect(IconHhlColumn.aboveGround(lowestFull, heights: halfAsl) == Float(9272 - 531))
        let surface = IconHhlColumn.halfLevelASL(halfAsl, halfLevel: 4)
        #expect(surface == 531)
        #expect(IconHhlColumn.aboveGround(surface, heights: halfAsl) == 0)
        #expect(IconHhlColumn.halfLevelASL(halfAsl, halfLevel: 5) == nil)

        // A missing surface gives NaN, never an ASL value labelled as AGL.
        let broken: [Float] = [22000, .nan]
        #expect(IconHhlColumn.aboveGround(22000, heights: broken)?.isNaN == true)
    }

    @Test func levelNamesRoundTrip() {
        let column = ForecastHeightVariable(rawValue: "temperature_level65")
        #expect(column?.modelLevel == true)
        #expect(column?.rawValue == "temperature_level65")
        let fixed = ForecastHeightVariable(rawValue: "temperature_80m")
        #expect(fixed?.modelLevel == false)
        #expect(fixed?.rawValue == "temperature_80m")
        #expect(ForecastVariable(rawValue: "wind_w_level66")?.rawValue == "wind_w_level66")
        #expect(ForecastVariable(rawValue: "rain_water_level65")?.rawValue == "rain_water_level65")
    }

    /// `hiresTemp` is the full column. `modelLevel` stays the 80/120/180 m surface fields.
    @Test func hiresTempCoversAllLevels() {
        let expectedFullVars: Set<IconModelLevelVariableType> = [
            .wind_u_component, .wind_v_component, .temperature, .specific_humidity, .pressure,
            .cloud_water, .cloud_ice, .cloud_cover
        ]
        let hydrometeors: Set<IconModelLevelVariableType> = [.rain_water, .snow_water, .graupel_water]
        for domain in [IconDownloadDomains.iconD2, .iconEu, .icon] {
            let n = domain.numberOfModelFullLevels
            let nHalf = domain.numberOfModelHalfLevels
            let vars = DownloadIconCommand.VariableGroup.hiresTemp.variables(domain: domain)
            let levelVars = vars.compactMap { $0 as? IconModelLevelVariable }
            let extra = domain == .iconD2 ? hydrometeors.count * IconModelLevelVariableType.iconD2HydrometeorLevels.count : 0
            #expect(levelVars.count == vars.count)
            #expect(levelVars.count == n * expectedFullVars.count + nHalf + extra)
            let fullVars = levelVars.filter { !$0.variable.isHalfLevel }
            let halfVars = levelVars.filter { $0.variable.isHalfLevel }
            #expect(Set(fullVars.map { $0.level }) == Set(1...n))
            for level in 1...n {
                var expected = expectedFullVars
                if domain == .iconD2 && IconModelLevelVariableType.iconD2HydrometeorLevels.contains(level) {
                    expected.formUnion(hydrometeors)
                }
                #expect(Set(fullVars.filter { $0.level == level }.map { $0.variable }) == expected)
            }
            #expect(halfVars.allSatisfy { $0.variable == .wind_w })
            #expect(halfVars.map { $0.level }.sorted() == Array(1...nHalf))
        }
    }

    @Test func modelLevelKeepsUpstreamSemantics() {
        #expect(DownloadIconCommand.VariableGroup.modelLevel.siblingRealm == nil)
        #expect(DownloadIconCommand.VariableGroup.hiresTemp.siblingRealm == "hires-temp")
        for domain in [IconDownloadDomains.iconD2, .iconEu, .icon] {
            let vars = DownloadIconCommand.VariableGroup.modelLevel.variables(domain: domain)
            #expect(vars.allSatisfy { ($0 as? IconModelLevelVariable) == nil })
            #expect(vars.allSatisfy { domain.getVarAndLevel($0)?.cat == "model-level" })
            let expected = IconSurfaceVariable.allCases.filter { domain.getVarAndLevel($0)?.cat == "model-level" }
            #expect(vars.count == expected.count)
        }
    }

    /// Model elevation and model surface pressure ride the deterministic surface catalogs.
    /// Ensemble lists omit them so the HSURF copy does not run and `ps` is not fetched twice.
    @Test func modelOrographyFieldsFollowDeterministicSurfaceGroups() {
        let fields: [IconSurfaceVariable] = [.model_elevation, .surface_pressure_model]
        let groups: [DownloadIconCommand.VariableGroup] = [.all, .surface, .surfaceAndPressure]
        for domain in [IconDownloadDomains.iconD2, .iconEu, .icon] {
            for group in groups {
                let surface = group.variables(domain: domain).compactMap { $0 as? IconSurfaceVariable }
                for field in fields {
                    #expect(surface.contains(field))
                }
            }
        }
        for domain in [IconDownloadDomains.iconD2Eps, .iconEuEps, .iconEps] {
            for group in groups {
                let surface = group.variables(domain: domain).compactMap { $0 as? IconSurfaceVariable }
                for field in fields {
                    #expect(!surface.contains(field))
                }
            }
        }

        #expect(IconDownloadDomains.iconD2.getVarAndLevel(IconSurfaceVariable.cloud_base)?.variable == "ceiling")
        #expect(IconDownloadDomains.iconEu.getVarAndLevel(IconSurfaceVariable.cloud_base)?.variable == "ceiling")
        #expect(IconDownloadDomains.icon.getVarAndLevel(IconSurfaceVariable.cloud_base) == nil)
        #expect(IconDownloadDomains.iconD2.getVarAndLevel(IconSurfaceVariable.model_elevation) == nil)
        #expect(IconDownloadDomains.iconD2.getVarAndLevel(IconSurfaceVariable.surface_pressure_model)?.variable == "ps")
        #expect(IconDownloadDomains.iconEps.getVarAndLevel(IconSurfaceVariable.surface_pressure_model) == nil)
        #expect(IconDownloadDomains.iconEuEps.getVarAndLevel(IconSurfaceVariable.surface_pressure_model) == nil)
        #expect(IconDownloadDomains.iconD2Eps.getVarAndLevel(IconSurfaceVariable.surface_pressure_model) == nil)
        #expect(IconSurfaceVariable.surface_pressure_model.storePreviousForecast)
        #expect(!IconSurfaceVariable.model_elevation.storePreviousForecast)
    }

    /// Only sibling names are diverted to the model-level writer.
    @Test func divertedNames() {
        #expect(IconModelLevelVariable(rawValue: "temperature_level65")?.kind == .level(.temperature, 65))
        #expect(IconModelLevelVariable(rawValue: "temperature_80m")?.kind == .surface(.temperature_80m))
        #expect(IconModelLevelVariable(rawValue: "freezing_level_height") == nil)
        #expect(IconModelLevelVariable(rawValue: "temperature_850hPa") == nil)
        #expect(IconModelLevelVariable(rawValue: "temperature_2m") == nil)
    }

    /// The SDK has no model-level field. A level must not be reported as an altitude in metres.
    @Test func flatBuffersDoesNotMapLevelToAltitude() throws {
        let level = try #require(ForecastHeightVariable(rawValue: "temperature_level65"))
        #expect(level.getFlatBuffersMeta().variable == .undefined)
        #expect(level.getFlatBuffersMeta().altitude == 0)
        let fixed = try #require(ForecastHeightVariable(rawValue: "temperature_80m"))
        #expect(fixed.getFlatBuffersMeta().variable == .temperature)
        #expect(fixed.getFlatBuffersMeta().altitude == 80)
    }

    /// `hiresTemp` must not share the sibling's unsuffixed spatial file. Surface stays on the parent file.
    /// Pressure groups, including the global split, share `latest_pressure-level.json`.
    @Test func spatialRealmsDoNotClash() {
        #expect(DownloadIconCommand.VariableGroup.surface.realm == nil)
        #expect(DownloadIconCommand.VariableGroup.surfaceAndPressure.realm == nil)
        #expect(DownloadIconCommand.VariableGroup.hiresTemp.realm == nil)
        #expect(DownloadIconCommand.VariableGroup.hiresTemp.siblingRealm == "hires-temp")
        #expect(DownloadIconCommand.VariableGroup.modelLevel.realm == "model-level")
        #expect(DownloadIconCommand.VariableGroup.pressureLevel.realm == "pressure-level")
        #expect(DownloadIconCommand.VariableGroup.pressureLevelGt500.realm == "pressure-level")
        #expect(DownloadIconCommand.VariableGroup.pressureLevelLtE500.realm == "pressure-level")
        #expect(DownloadIconCommand.VariableGroup.pressureLevel.siblingRealm == nil)
        #expect(DownloadIconCommand.VariableGroup.pressureLevelGt500.siblingRealm == nil)
        #expect(DownloadIconCommand.VariableGroup.pressureLevelLtE500.siblingRealm == nil)
    }

    @Test func hhlMissingFileErrorIsDescriptive() {
        let msg = "\(IconModelLevelError.staticFileMissing(domain: "icon-d2-native"))"
        #expect(msg.contains("hhl.om"))
        #expect(msg.contains("icon-d2-native"))
    }

    @Test func modelLevelOutOfRangeErrorIsDescriptive() {
        let msg = "\(IconModelLevelError.levelOutOfRange(level: 200, max: 65, domain: "icon-d2-native"))"
        #expect(msg.contains("200"))
        #expect(msg.contains("1...65"))
        #expect(msg.contains("icon-d2-native"))
    }

    /// 0.01 mm storage. Convective snowfall is added into the stored field and keeps its own factor.
    @Test func precipitationStoresHundredthsOfAMillimetre() {
        for variable in [IconSurfaceVariable.precipitation, .rain, .showers, .snowfall_water_equivalent] {
            #expect(variable.scalefactor == 100)
        }
        for variable in [DwdIconD2EpsGlobalVariable.precipitation, .rain, .showers, .snowfall_water_equivalent] {
            #expect(variable.scalefactor == 100)
        }
        #expect(DwdIconEuEpsGlobalVariable.precipitation.scalefactor == 100)
        #expect(DwdIconEuEpsGlobalVariable.snowfall_water_equivalent.scalefactor == 100)
        #expect(DwdIconEpsGlobalVariable.precipitation.scalefactor == 100)
        #expect(IconSurfaceVariable.snowfall_convective_water_equivalent.scalefactor == 10)
    }

    @Test func hydrometeorStoredOnlyOnIconD2LowestLevels() {
        #expect(IconModelLevelVariableType.rain_water.hydrometeorAvailability(domain: .iconD2, level: 65) == .stored)
        #expect(IconModelLevelVariableType.snow_water.hydrometeorAvailability(domain: .iconEu, level: 65) == .notPublished)
        #expect(IconModelLevelVariableType.graupel_water.hydrometeorAvailability(domain: .iconD2, level: 60) == .notPublished)
        #expect(IconModelLevelVariableType.rain_water.hydrometeorAvailability(domain: .iconD2Ruc, level: 65) == .notPublished)
    }

    @Test func hydrometeorNotPublishedErrorIsDescriptive() {
        let msg = "\(IconModelLevelError.hydrometeorNotPublished(variable: "rain_water", level: 60, domain: "icon-d2-native"))"
        #expect(msg.contains("rain_water_level60"))
        #expect(msg.contains("63...65"))
        #expect(msg.contains("icon-d2-native"))
    }

    @Test func precipitatingHydrometeorsUseCloudWaterPacking() {
        let cases: [(IconModelLevelVariable, String)] = [
            (IconModelLevelVariable(variable: .rain_water, level: 65), "qr"),
            (IconModelLevelVariable(variable: .snow_water, level: 64), "qs"),
            (IconModelLevelVariable(variable: .graupel_water, level: 63), "qg")
        ]
        for (variable, dwdName) in cases {
            #expect(variable.getVarAndLevel(domain: .iconD2)?.variable == dwdName)
            #expect(variable.getVarAndLevel(domain: .iconD2)?.cat == "model-level")
            #expect(variable.getVarAndLevel(domain: .iconD2)?.level == variable.level)
            let stored = variable as any GenericVariable
            #expect(stored.omFileCompression == .pfor_delta2d_int16_logarithmic)
            #expect(stored.scalefactor == 30000)
            #expect(stored.unit == .gramPerKilogram)
            #expect(variable.multiplyAdd?.multiply == 1000)
        }
    }

    @Test func specificHumidityUsesLogarithmicCompression() {
        let qv: any GenericVariable = IconModelLevelVariable(variable: .specific_humidity, level: 60)
        let water: any GenericVariable = IconModelLevelVariable(variable: .cloud_water, level: 60)
        let ice: any GenericVariable = IconModelLevelVariable(variable: .cloud_ice, level: 60)
        let t: any GenericVariable = IconModelLevelVariable(variable: .temperature, level: 60)
        #expect(qv.omFileCompression == .pfor_delta2d_int16_logarithmic)
        #expect(water.omFileCompression == .pfor_delta2d_int16_logarithmic)
        #expect(ice.omFileCompression == .pfor_delta2d_int16_logarithmic)
        #expect(qv.scalefactor == 10000)
        let p: any GenericVariable = IconModelLevelVariable(variable: .pressure, level: 1)
        #expect(p.omFileCompression == .pfor_delta2d_int16_logarithmic)
        #expect(t.omFileCompression == .pfor_delta2d_int16)
        #expect((IconSurfaceVariable.temperature_2m as any GenericVariable).omFileCompression == .pfor_delta2d_int16)
    }

    @Test func logarithmicCompressionPreservesDryLayerQv() async throws {
        let values: [Float] = [0.0004, 0.05, 0.5, 5.0, 25.0]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("test_qv_log.om").path
        try FileManager.default.removeItemIfExists(at: file)
        defer { try? FileManager.default.removeItem(atPath: file) }
        try values.writeOmFile(file: file, dimensions: [values.count], chunks: [values.count], compression: .pfor_delta2d_int16_logarithmic, scalefactor: 10000)
        let reader = try await OmFileReader(file: file).expectArray(of: Float.self)
        let back = try await reader.read()
        #expect(back[0] > 0)
        #expect(abs(back[0] - 0.0004) < 3e-4)
        for (a, b) in zip(values, back) where a >= 0.05 {
            #expect(abs(a - b) / a < 0.01)
        }
    }

    /// Global model-top pressure (about 0.02 hPa) survives, and surface pressure fits int16.
    @Test func logarithmicCompressionKeepsTopPressure() async throws {
        let values: [Float] = [0.024, 0.3, 5, 300, 1050]
        let scale = IconModelLevelVariable(variable: .pressure, level: 1).scalefactor
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("test_p_log.om").path
        try FileManager.default.removeItemIfExists(at: file)
        defer { try? FileManager.default.removeItem(atPath: file) }
        try values.writeOmFile(file: file, dimensions: [values.count], chunks: [values.count], compression: .pfor_delta2d_int16_logarithmic, scalefactor: scale)
        let reader = try await OmFileReader(file: file).expectArray(of: Float.self)
        let back = try await reader.read()
        #expect(abs(back[0] - 0.024) / 0.024 < 0.05)
        #expect(abs(back[4] - 1050) < 0.3)
        for (a, b) in zip(values, back) {
            #expect(abs(a - b) / a < 0.05)
        }
    }
}
