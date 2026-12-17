import Testing
@testable import siptrack

/// What the camera and its preview say about who sees the shot.
struct CameraCopyTests {
    @Test func aPhotoForFriendsSaysSoAndForHowLong() {
        #expect(CameraCopy.title(privateLine: nil) == "Photo for your friends")
        #expect(CameraCopy.footnote(privateLine: nil) == "Friends see it right after Post · gone in 24 h")
    }

    @Test func aPhotoThatStaysOnThePhoneSaysWhyAndHasNoTitle() {
        let line = PhotoPosting.incognitoLine
        #expect(CameraCopy.title(privateLine: line) == nil)
        #expect(CameraCopy.footnote(privateLine: line) == line)
    }

    @Test func noLineNamesAPlace() {
        let lines = [CameraCopy.forFriends, CameraCopy.friendsLine]
        for word in ["location", "where", "near"] {
            #expect(!lines.contains { $0.lowercased().contains(word) })
        }
    }
}
