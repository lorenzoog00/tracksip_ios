import Foundation
import Testing
@testable import siptrack

/// What each frame of the recap's video shows.
struct ReelPlanTests {
    @Test func eachPhotoIsHeldThenTheNumbers() {
        let plan = ReelPlan(photos: 3)
        #expect(plan.frameCount == 3 * ReelPlan.photoFrames + ReelPlan.summaryFrames)
        #expect(plan.layers(atFrame: 0).map(\.plate) == [.photo(0), .words(0)])
        #expect(plan.layers(atFrame: plan.frameCount - 1).map(\.plate) == [.summary])
        #expect(plan.layers(atFrame: plan.frameCount).isEmpty)
        #expect(Set(plan.plates) == Set((0..<plan.frameCount).flatMap { plan.layers(atFrame: $0).map(\.plate) }))
    }

    /// Over a cut the two photos sum to one, so the picture never dips to black, and the words
    /// of the photo going out are gone before the next ones show.
    @Test func aCutCrossesThePhotos() {
        let plan = ReelPlan(photos: 2)
        for frame in ReelPlan.photoFrames..<(ReelPlan.photoFrames + ReelPlan.cutFrames) {
            let layers = plan.layers(atFrame: frame)
            let opaque = layers.filter(\.plate.isOpaque).map(\.opacity).reduce(0, +)
            #expect(abs(opaque - 1) < 1e-9)
            let words = layers.filter { !$0.plate.isOpaque && $0.opacity > 0 }
            #expect(words.count <= 1)
        }
        #expect(plan.layers(atFrame: ReelPlan.photoFrames + ReelPlan.cutFrames).map(\.plate) == [.photo(1), .words(1)])
    }

    @Test func aPhotoPushesInSlowly() {
        let plan = ReelPlan(photos: 1)
        let scales = (0..<ReelPlan.photoFrames).compactMap { plan.layers(atFrame: $0).first?.scale }
        #expect(scales.first == 1)
        #expect(zip(scales, scales.dropFirst()).allSatisfy { $0 < $1 })
        #expect((scales.last ?? 0) < ReelPlan.kenBurns)
    }

    @Test func aNightWithoutPhotosIsItsNumbers() {
        let plan = ReelPlan(photos: 0)
        #expect(plan.frameCount == ReelPlan.summaryFrames)
        #expect(plan.plates == [.summary])
        #expect(plan.layers(atFrame: 0) == [ReelPlan.Layer(plate: .summary)])
    }
}
