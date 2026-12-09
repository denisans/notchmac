//
//  TabSelectionView.swift
//  boringNotch
//
//  Created by Hugo Persson on 2024-08-25.
//

import Defaults
import SwiftUI

struct TabModel: Identifiable {
    let id = UUID()
    let label: String
    let icon: String
    let view: NotchViews
}

let allTabs = [
    TabModel(label: "Home", icon: "house.fill", view: .home),
    TabModel(label: "Shelf", icon: "tray.fill", view: .shelf),
    TabModel(label: "Stats", icon: "chart.xyaxis.line", view: .stats),
    TabModel(label: "Claude", icon: "sparkles", view: .claude),
    TabModel(label: "Focus", icon: "timer", view: .focus),
    TabModel(label: "Play", icon: "gamecontroller.fill", view: .game),
    TabModel(label: "Clip", icon: "doc.on.clipboard", view: .clipboard)
]

/// Tabs currently enabled in settings.
@MainActor var tabs: [TabModel] {
    allTabs.filter { tab in
        switch tab.view {
        case .shelf: return Defaults[.boringShelf]
        case .stats: return Defaults[.showSystemStats]
        case .claude: return Defaults[.showClaudeTab]
        case .focus: return Defaults[.showPomodoroTab]
        case .game: return Defaults[.showGameTab]
        case .clipboard: return Defaults[.showClipboardTab]
        case .home: return true
        }
    }
}

struct TabSelectionView: View {
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @Namespace var animation
    var body: some View {
        let visible = tabs
        // The space left of the hardware notch fits about four tabs at the default spacing;
        // tighten the spacing when there are more so the last tab doesn't slide under the notch.
        // (5 tabs at 8 pt ≈ 165 pt, 6 at 5 pt ≈ 162 pt, 7 at 4 pt ≈ 175 pt; the space is about 185 pt.)
        let padding: CGFloat = visible.count > 6 ? 4 : visible.count > 5 ? 5 : (visible.count > 4 ? 8 : 15)
        HStack(spacing: 0) {
            ForEach(visible) { tab in
                    TabButton(label: tab.label, icon: tab.icon, selected: coordinator.currentView == tab.view,
                              horizontalPadding: padding) {
                        withAnimation(.smooth) {
                            coordinator.currentView = tab.view
                        }
                    }
                    .frame(height: 26)
                    .foregroundStyle(tab.view == coordinator.currentView ? .white : .gray)
                    .background {
                        if tab.view == coordinator.currentView {
                            Capsule()
                                .fill(coordinator.currentView == tab.view ? Color(nsColor: .secondarySystemFill) : Color.clear)
                                .matchedGeometryEffect(id: "capsule", in: animation)
                        } else {
                            Capsule()
                                .fill(coordinator.currentView == tab.view ? Color(nsColor: .secondarySystemFill) : Color.clear)
                                .matchedGeometryEffect(id: "capsule", in: animation)
                                .hidden()
                        }
                    }
            }
        }
        .clipShape(Capsule())
    }
}

#Preview {
    BoringHeader().environmentObject(BoringViewModel())
}
