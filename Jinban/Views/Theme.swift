import SwiftUI
import JinbanCore

enum Theme {
    static let green = Color(red: 0.11, green: 0.29, blue: 0.23)
    static let ink = Color(red: 0.10, green: 0.21, blue: 0.18)
    static let gold = Color(red: 0.69, green: 0.53, blue: 0.26)
    static let paper = Color(red: 0.96, green: 0.96, blue: 0.94)
    static let soft = Color(red: 0.90, green: 0.93, blue: 0.87)
}
struct PaperCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { VStack(alignment: .leading, spacing: 14) { content }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(.background, in: RoundedRectangle(cornerRadius: 19)) }
}
struct Metric: View {
    var name: String
    var value: String
    var body: some View { VStack(alignment: .leading, spacing: 10) { Text(name).font(.caption).foregroundStyle(.secondary); Text(value).font(.headline).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1) }.frame(maxWidth: .infinity, alignment: .leading) }
}
struct MoneyRow: View {
    var title: String
    var amount: Decimal
    var body: some View { HStack { Text(title).foregroundStyle(.secondary); Spacer(); Text("¥" + amount.yuan).monospacedDigit() }.font(.subheadline) }
}
extension View {
    func paperBackground() -> some View { scrollContentBackground(.hidden).background(Theme.paper) }
    func primaryButton() -> some View { buttonStyle(.borderedProminent).controlSize(.large).tint(Theme.green) }
}
extension OrderState {
    var label: String { switch self { case .draft: return "本地草稿"; case .completed: return "已完结"; case .voided: return "已作废"; case .returned: return "已退货" } }
}
extension Date {
    var shortTime: String { formatted(date: .omitted, time: .shortened) }
    var shortDate: String { formatted(date: .abbreviated, time: .shortened) }
}
