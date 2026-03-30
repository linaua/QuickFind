import SwiftUI
import AppKit

// MARK: - ContentView
struct ContentView: View {
    @ObservedObject var viewModel: ContentViewModel
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            if !viewModel.filteredApps.isEmpty {
                separatorLine
                resultsList
            }
        }
        // ← ВИПРАВЛЕННЯ: прибрали фіксовану ширину, додали maxWidth
        .frame(maxWidth: .infinity)
        .background(glassMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.45), radius: 36, x: 0, y: 18)
        .padding(44)
        .onReceive(viewModel.focusTrigger) { isFocused = true }
    }

    // MARK: Search Bar
    private var searchBar: some View {
        HStack(spacing: 14) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(.secondary)

            TextField(
                viewModel.isLoading ? "Завантаження програм…" : "Пошук програм…",
                text: $viewModel.searchText
            )
            .textFieldStyle(.plain)
            .font(.system(size: 22, weight: .light))
            .foregroundStyle(.primary)
            .focused($isFocused)
            .disabled(viewModel.isLoading)

            if !viewModel.searchText.isEmpty {
                Button {
                    viewModel.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
    }

    // MARK: Separator
    private var separatorLine: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.07))
            .frame(height: 1)
    }

    // MARK: Results List
    private var resultsList: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(
                        Array(viewModel.filteredApps.enumerated()),
                        id: \.element.id
                    ) { idx, app in
                        AppRow(app: app, isSelected: idx == viewModel.selectedIndex)
                            .id(idx) // ← ВИПРАВЛЕННЯ: розкоментували .id для scrollTo
                            .contentShape(Rectangle())
                            .onTapGesture {
                                viewModel.selectedIndex = idx
                                viewModel.launch(app)
                            }
                            .onHover { hovering in
                                if hovering { viewModel.selectedIndex = idx }
                            }
                    }
                }
                .padding(.vertical, 8)
            }
            .frame(maxHeight: 380)
            .onChange(of: viewModel.selectedIndex) { newIdx in
                withAnimation(.easeInOut(duration: 0.1)) {
                    proxy.scrollTo(newIdx, anchor: nil)
                }
            }
        }
    }

    // MARK: Background
    private var glassMaterial: some View {
        ZStack {
            VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
            Color.black.opacity(0.06)
        }
    }
}

// MARK: - NSVisualEffectView Wrapper
struct VisualEffectView: NSViewRepresentable {
    let material    : NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material     = material
        v.blendingMode = blendingMode
        v.state        = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - App Row
struct AppRow: View {
    let app       : AppInfo
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: app.icon)
                .resizable()
                .interpolation(.high)
                .antialiased(true)
                .frame(width: 36, height: 36)

            Text(app.name)
                .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer()

            if isSelected {
                Label("Відкрити", systemImage: "return")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.secondary.opacity(0.12))
                    )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
                .padding(.horizontal, 8)
        )
        .animation(.easeInOut(duration: 0.1), value: isSelected)
    }
}

// MARK: - Preview
#Preview {
    ContentView(viewModel: ContentViewModel())
        .frame(width: 680, height: 520)
}
