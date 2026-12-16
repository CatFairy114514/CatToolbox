import Foundation
import Testing

@testable import ToolboxKit

@Test func toolOrderSurvivesModulesAddedAndRemoved() throws {
    let a = ToolDescriptor(id: "one", name: "第一个", symbol: "sun.max")
    let b = ToolDescriptor(id: "two", name: "第二个", symbol: "moon")
    let c = ToolDescriptor(id: "three", name: "第三个", symbol: "star", pinByDefault: false)
    var layout = ToolLayout()
    layout.merge([a, b])
    layout.shift("two", by: -1)
    layout.show("one", false)
    layout.merge([a, b, c])
    #expect(layout.order == ["two", "one", "three"])
    #expect(layout.visible == ["two"])
    layout.show("three", true)
    layout.move(from: [2], to: 0)
    #expect(layout.visible == ["three", "two"])
    layout.merge([a, c])
    #expect(layout.visible == ["three"])
    #expect(layout.order == ["three", "one"])
    let data = try JSONEncoder().encode(layout)
    #expect(try JSONDecoder().decode(ToolLayout.self, from: data) == layout)
}
@Test @MainActor func localJournalIsBounded() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let journal = ActivityJournal(directory: dir)
    for i in 0...ActivityJournal.limit { journal.append(message: String(i)) }
    #expect(journal.items.count == ActivityJournal.limit)
    #expect(ActivityJournal(directory: dir).items.last?.message == "1")
    journal.clear()
    #expect(ActivityJournal(directory: dir).items.isEmpty)
}
