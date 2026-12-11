import SwiftUI
import SmithCore

/// Set when a screen is shown as a page in the main window (under the tabs);
/// its close button goes back to Today instead of dismissing a sheet.
private struct PageCloseKey: EnvironmentKey { static let defaultValue: (@MainActor () -> Void)? = nil }
/// Set when the screen around it already shows the title (the redesign's title bar).
private struct HidesPageTitleKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var pageClose: (@MainActor () -> Void)? {
        get { self[PageCloseKey.self] }
        set { self[PageCloseKey.self] = newValue }
    }
    var hidesPageTitle: Bool {
        get { self[HidesPageTitleKey.self] }
        set { self[HidesPageTitleKey.self] = newValue }
    }
}

/// A titled screen: Today, Goals, Me and Settings. In the main window it's a
/// full-width page under the tabs; presented on its own (an editor) it's a glass sheet.
struct GlassSheet<Content: View>: View {
    let title: String
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pageClose) private var pageClose
    @Environment(\.hidesPageTitle) private var hidesPageTitle
    @ViewBuilder var content: Content

    var body: some View {
        if let pageClose {
            VStack(alignment: .leading, spacing: 22) {
                // No title row at all when the title is empty (the Today page: its tab says
                // what it is, and changing tabs closes it), so the content starts at the top
                if !title.isEmpty && !hidesPageTitle {
                    HStack {
                        Text(title).font(Theme.rounded(16, .semibold)).foregroundStyle(Theme.text)
                        Spacer()
                        Button { pageClose() } label: {
                            Image(systemName: "xmark").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.soft)
                                .frame(width: 44, height: 44).overlay(Circle().stroke(.white.opacity(0.13)))
                        }
                        .buttonStyle(.tap).help("Back to Home").accessibilityLabel("Back to Home")
                    }
                }
                ScrollView { VStack(alignment: .leading, spacing: 16) { content }.lineSpacing(Theme.readingSpacing).padding(.bottom, 32).frame(maxWidth: .infinity, alignment: .leading) }
                    .scrollIndicators(.hidden)
            }
            .foregroundStyle(Theme.text)
        } else {
            ZStack {
                NightBackground()
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Caption(title, size: 12, color: Theme.text)
                        Spacer()
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.dim)
                                .padding(10).background(.ultraThinMaterial, in: Circle())
                        }.buttonStyle(.tap).accessibilityLabel("Close")
                    }
                    .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 12)
                    ScrollView { VStack(alignment: .leading, spacing: 16) { content }.lineSpacing(Theme.readingSpacing).padding(.horizontal, 24).padding(.bottom, 32).frame(maxWidth: .infinity, alignment: .leading) }
                }
            }
            .environment(\.colorScheme, .dark)
            .foregroundStyle(Theme.text)
            #if os(macOS)
            .frame(minWidth: 460, minHeight: 560)
            #endif
            .privacyCover()
            // Locked while a sheet is open: it closes with everything else
            .onChange(of: app.chronicles.isLocked) { _, locked in if locked { dismiss() } }
        }
    }
}
