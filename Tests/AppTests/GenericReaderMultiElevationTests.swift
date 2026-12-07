import Testing
@testable import App

@Suite struct GenericReaderMultiElevationTests {
    @Test func missingHigherReaderDoesNotHideLowerElevation() {
        let lower = HeightReader(modelLat: 47.1, modelLon: 15.2, modelElevation: .elevation(561), targetElevation: 561)
        let higher = HeightReader(modelLat: 47.125, modelLon: 15.25, modelElevation: .noData, targetElevation: .nan)
        let mixed = GenericReaderMultiSameType<ForecastVariableDaily>(reader: [lower, higher])

        #expect(mixed.targetElevation == 561)
        #expect(mixed.modelElevation.numeric == 561)
        #expect(mixed.modelLat == 47.125)
        #expect(mixed.modelLon == 15.25)
    }

    @Test func finiteHigherElevationRemains() {
        let lower = HeightReader(modelLat: 47.1, modelLon: 15.2, modelElevation: .elevation(400), targetElevation: 400)
        let higher = HeightReader(modelLat: 47.125, modelLon: 15.25, modelElevation: .elevation(806), targetElevation: 806)
        let mixed = GenericReaderMultiSameType<ForecastVariableDaily>(reader: [lower, higher])

        #expect(mixed.targetElevation == 806)
        #expect(mixed.modelElevation.numeric == 806)
        #expect(mixed.modelLat == 47.125)
        #expect(mixed.modelLon == 15.25)
    }

    @Test func everyMissingElevationStaysMissing() {
        let reader = HeightReader(modelLat: 47.125, modelLon: 15.25, modelElevation: .noData, targetElevation: .nan)
        let mixed = GenericReaderMultiSameType<ForecastVariableDaily>(reader: [reader])

        #expect(mixed.targetElevation.isNaN)
        #expect(mixed.modelElevation.numeric.isNaN)
    }

    @Test func plainMultiReaderUsesTheSameHeight() {
        let lower = PlainHeightReader(modelLat: 47.1, modelLon: 15.2, modelElevation: .elevation(561), targetElevation: 561)
        let higher = PlainHeightReader(modelLat: 47.125, modelLon: 15.25, modelElevation: .noData, targetElevation: .nan)
        let mixed = GenericReaderMulti<ForecastVariableDaily>(reader: [lower, higher])

        #expect(mixed.targetElevation == 561)
        #expect(mixed.modelElevation.numeric == 561)
        #expect(mixed.modelLat == 47.125)
        #expect(mixed.modelLon == 15.25)
    }

    private struct HeightReader: GenericReaderOptionalProtocol {
        typealias VariableOpt = ForecastVariableDaily
        let modelLat: Float
        let modelLon: Float
        let modelElevation: ElevationOrSea
        let targetElevation: Float
        let modelDtSeconds = 3600

        func getStatic(type: ReaderStaticVariable) async throws -> Float? { nil }
        func get(variable: ForecastVariableDaily, time: TimerangeDtAndSettings) async throws -> DataAndUnit? { nil }
        func prefetchData(variable: ForecastVariableDaily, time: TimerangeDtAndSettings) async throws -> Bool { false }
    }

    private struct PlainHeightReader: GenericReaderProtocol {
        typealias MixingVar = ForecastVariableDaily
        let modelLat: Float
        let modelLon: Float
        let modelElevation: ElevationOrSea
        let targetElevation: Float
        let modelDtSeconds = 3600

        func getStatic(type: ReaderStaticVariable) async throws -> Float? { nil }
        func get(variable: ForecastVariableDaily, time: TimerangeDtAndSettings) async throws -> DataAndUnit {
            DataAndUnit([], .celsius)
        }
        func prefetchData(variable: ForecastVariableDaily, time: TimerangeDtAndSettings) async throws {}
    }
}
