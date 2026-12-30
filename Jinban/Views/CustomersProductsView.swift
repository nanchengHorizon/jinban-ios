import SwiftUI
import PhotosUI
import UserNotifications
import JinbanCore

struct CustomersProductsView: View {
    @Environment(AppModel.self) private var model
    var open: (AppSheet) -> Void
    @State private var selection = 0
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("内容", selection: $selection) { Text("我的客户").tag(0); Text("商品相册").tag(1) }.pickerStyle(.segmented)
                if selection == 0 {
                    ForEach(model.customers) { customer in
                        Button { open(.customer(customer)) } label: {
                            PaperCard {
                                HStack { Label(customer.name, systemImage: "person.crop.circle"); Spacer(); if let follow = customer.followUp { Text(follow, style: .date).font(.caption).foregroundStyle(Theme.gold) } }
                                if !customer.note.isEmpty { Text(customer.note).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                                Text("预算 \(customer.budget.isEmpty ? "未填写" : customer.budget) · 圈口 \(customer.ringSize.isEmpty ? "未填写" : customer.ringSize)").font(.caption2).foregroundStyle(.secondary)
                            }
                        }.buttonStyle(.plain)
                    }
                    Button { open(.customer(nil)) } label: { Label("添加客户", systemImage: "plus") }.primaryButton()
                    Text("意向与跟进保存在员工手机。完结订单只携带其中关联的客户称呼和电话。").font(.caption).foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(model.products) { product in
                            PaperCard {
                                if let name = product.photoFilename, let path = try? DiskStore.photo(name), let image = UIImage(contentsOfFile: path.path) {
                                    Image(uiImage: image).resizable().scaledToFill().frame(height: 130).frame(maxWidth: .infinity).clipped().clipShape(RoundedRectangle(cornerRadius: 10))
                                } else { Image(systemName: "circle").font(.system(size: 48, weight: .thin)).foregroundStyle(Theme.gold).frame(maxWidth: .infinity, minHeight: 130) }
                                Text(product.name).font(.subheadline)
                                Text(product.category + " · " + product.weight.plain + "g").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Button { open(.product) } label: { Label("添加商品与照片", systemImage: "plus") }.primaryButton()
                }
            }.padding(20)
        }.paperBackground()
    }
}

struct CustomerEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var existing: Customer?
    @State private var name = ""
    @State private var phone = ""
    @State private var budget = ""
    @State private var ringSize = ""
    @State private var note = ""
    @State private var followUp = Date().addingTimeInterval(86400)
    @State private var hasFollowUp = false
    @State private var newHistory = ""
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("客户资料") {
                    TextField("称呼", text: $name)
                    TextField("电话（选填）", text: $phone).keyboardType(.phonePad)
                    TextField("预算", text: $budget)
                    TextField("圈口 / 尺寸", text: $ringSize)
                    TextField("意向款式与备注", text: $note, axis: .vertical).lineLimit(3...6)
                }
                Section("回访") {
                    Toggle("设置回访时间与提醒", isOn: $hasFollowUp)
                    if hasFollowUp { DatePicker("回访时间", selection: $followUp, in: Date()...) }
                    TextField("新增跟进记录", text: $newHistory, axis: .vertical).lineLimit(2...4)
                }
                if let existing, !existing.history.isEmpty { Section("历史跟进") { ForEach(Array(existing.history.enumerated()), id: \.offset) { _, text in Text(text).font(.caption) } } }
                if let error { Text(error).foregroundStyle(.red).font(.caption) }
            }.paperBackground().navigationTitle(existing == nil ? "添加客户" : "客户跟进")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("保存") { save() }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                }
                .onAppear {
                    guard let existing else { return }
                    name = existing.name; phone = existing.phone; budget = existing.budget; ringSize = existing.ringSize; note = existing.note
                    if let date = existing.followUp { hasFollowUp = true; followUp = date }
                }
        }
    }
    private func save() {
        do {
            guard let store = model.currentStore, let member = model.currentMember,
                  name.count <= 80, phone.count <= 40, note.count <= 2000, newHistory.count <= 2000 else { throw BusinessError.invalid("资料过长或店铺身份不可用。") }
            var customer = existing ?? Customer(storeID: store.id, ownerID: member.id, name: name)
            customer.name = name; customer.phone = phone; customer.budget = budget; customer.ringSize = ringSize; customer.note = note
            customer.followUp = hasFollowUp ? followUp : nil
            if !newHistory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { customer.history.append(Date().shortDate + " · " + newHistory) }
            try model.saveCustomer(customer)
            let id = "customer." + customer.id.uuidString
            let reminder = hasFollowUp, date = followUp
            Task {
                let center = UNUserNotificationCenter.current()
                center.removePendingNotificationRequests(withIdentifiers: [id])
                if reminder {
                    do {
                        if try await center.requestAuthorization(options: [.alert, .sound]) {
                            let content = UNMutableNotificationContent(); content.title = "客户回访提醒"; content.body = "打开金伴查看待跟进客户。"; content.sound = .default
                            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
                        }
                    } catch { model.report(error) }
                }
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct ProductEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var category = "黄金首饰"
    @State private var weight = "0"
    @State private var photo: PhotosPickerItem?
    @State private var photoData: Data?
    @State private var loading = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("商品资料") { TextField("商品名称", text: $name); TextField("商品类别", text: $category); TextField("克重", text: $weight).keyboardType(.decimalPad) }
                Section("照片") {
                    PhotosPicker(selection: $photo, matching: .images, photoLibrary: .shared()) { Label(loading ? "读取照片中…" : "选择商品照片", systemImage: "photo") }
                    if let photoData, let image = UIImage(data: photoData) { Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 220) }
                }
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
            }.paperBackground().navigationTitle("添加商品")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("保存") { save() }.disabled(name.isEmpty || loading) }
                }
                .task(id: photo) {
                    guard let photo else { return }; loading = true; defer { loading = false }
                    do {
                        guard let data = try await photo.loadTransferable(type: Data.self), data.count < 30_000_000,
                              let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.65), jpeg.count <= 5_000_000 else { throw BusinessError.invalid("照片无法读取或过大，请换一张较小图片。") }
                        photoData = jpeg
                    } catch { self.error = error.localizedDescription }
                }
        }
    }
    private func save() {
        do {
            guard let storeID = model.state.selectedStoreID, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw BusinessError.forbidden }
            var product = Product(storeID: storeID, name: name); product.category = category; product.weight = try Decimal.parse(weight)
            guard product.weight > 0 else { throw BusinessError.invalid("请输入正数克重。") }
            try model.saveProduct(product, image: photoData); dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
