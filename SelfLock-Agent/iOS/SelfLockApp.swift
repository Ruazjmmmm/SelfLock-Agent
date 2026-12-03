import FamilyControls
import ManagedSettings
import SwiftUI

@main
struct SelfLockApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ChatReply: Decodable {
    let reply: String
    let action: String
}

struct ChatMessage: Identifiable, Encodable {
    var id = UUID()
    let role: String
    let content: String

    enum CodingKeys: String, CodingKey { case role, content }
}

struct ContentView: View {
    @AppStorage("bridgeURL") private var bridgeURL = ""
    @AppStorage("selectedApps") private var selectedApps = Data()
    @AppStorage("locked") private var locked = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var token = ""
    @State private var draft = ""
    @State private var status = ""
    @State private var picking = false
    @State private var settings = false
    @State private var busy = false
    @State private var confirmLock = false
    @State private var selection = FamilyActivitySelection()
    @State private var messages: [ChatMessage] = []

    private let store = ManagedSettingsStore(named: .init("selflock"))

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(locked ? "专注已开启" : "专注未开启").font(.title2.bold())
                    Text("请在系统选择器里只勾选抖音。").font(.subheadline)
                    Button("授权并选择抖音") {
                        Task {
                            do {
                                try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
                                picking = true
                            } catch {
                                status = "屏幕使用时间授权失败。请检查系统设置。"
                            }
                        }
                    }
                    .disabled(locked)
                    Button(locked ? "解除屏蔽" : "屏蔽抖音") {
                        locked ? unlock() : lock()
                    }
                    .buttonStyle(.borderedProminent)
                    if !status.isEmpty { Text(status).font(.footnote) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .background(.indigo.opacity(0.09), in: RoundedRectangle(cornerRadius: 18))

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(messages) { message in
                                Text(message.content)
                                    .padding(12)
                                    .background(message.role == "user" ? Color.indigo.opacity(0.14) : Color.secondary.opacity(0.12),
                                                in: RoundedRectangle(cornerRadius: 14))
                                    .frame(maxWidth: .infinity, alignment: message.role == "user" ? .trailing : .leading)
                            }
                        }
                    }
                    .onChange(of: messages.count) { _ in
                        if let id = messages.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                    }
                }
                HStack {
                    TextField("输入消息", text: $draft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await send() } }
                    Button("发送") { Task { await send() } }
                        .disabled(busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding()
            .navigationTitle("SelfLock")
            .toolbar { Button("连接设置") { settings = true } }
        }
        .familyActivityPicker(isPresented: $picking, selection: $selection)
        .onChange(of: selection) { value in
            if let data = try? JSONEncoder().encode(value) { selectedApps = data }
        }
        .onAppear {
            if let saved = try? JSONDecoder().decode(FamilyActivitySelection.self, from: selectedApps) {
                selection = saved
            }
            if locked { lock() }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active && locked { lock() }
        }
        .alert("屏蔽已选择的 App？", isPresented: $confirmLock) {
            Button("屏蔽") { lock() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("确认系统选择器中已选抖音。")
        }
        .sheet(isPresented: $settings) {
            NavigationStack {
                Form {
                    TextField("桥接服务 HTTPS 地址", text: $bridgeURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                    SecureField("桥接访问令牌", text: $token)
                        .textInputAutocapitalization(.never)
                    Text("访问令牌仅在本次运行中保留。")
                }
                .navigationTitle("连接设置")
                .toolbar { Button("完成") { settings = false } }
            }
        }
    }

    private func lock() {
        guard AuthorizationCenter.shared.authorizationStatus == .approved else {
            unlock()
            status = "请先授权屏幕使用时间。"
            return
        }
        guard selection.applicationTokens.count == 1 else {
            unlock()
            status = "请在系统选择器里只选择抖音。"
            return
        }
        store.shield.applications = selection.applicationTokens
        locked = true
        status = ""
    }

    private func unlock() {
        store.shield.applications = nil
        locked = false
        status = ""
    }

    @MainActor
    private func send() async {
        let content = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !content.isEmpty else { return }
        guard content.count <= 1000 else {
            status = "单条消息最多 1000 字。"
            return
        }
        guard let base = URL(string: bridgeURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              base.scheme == "https", base.host != nil, !token.isEmpty else {
            status = "请先填写 HTTPS 服务地址和访问令牌。"
            return
        }

        var request = URLRequest(url: base.appendingPathComponent("chat"), timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let message = ChatMessage(role: "user", content: content)
        busy = true
        status = ""
        defer { busy = false }

        do {
            let history = Array(messages.suffix(6)) + [message]
            request.httpBody = try JSONEncoder().encode(["messages": history])
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            let result = try JSONDecoder().decode(ChatReply.self, from: data)
            messages.append(message)
            messages.append(ChatMessage(role: "assistant", content: result.reply))
            if draft.trimmingCharacters(in: .whitespacesAndNewlines) == content { draft = "" }
            if result.action == "suggest_lock" { confirmLock = true }
        } catch {
            status = "连接失败，请检查地址、访问令牌和服务端状态。"
        }
    }
}
