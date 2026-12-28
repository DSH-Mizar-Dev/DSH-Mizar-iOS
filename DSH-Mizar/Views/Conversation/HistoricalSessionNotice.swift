//
//  HistoricalSessionNotice.swift
//  DSH-Mizar
//
//  The floating read-only notice on an archived session page. It takes the
//  composer's place while the page is historical: same margins and a glass
//  bar instead of an input field. On a rounded full-screen phone the margins
//  match the composer's concentric resting footprint. Its corners use the
//  system's concentric rectangle so the bar follows the display's curvature.
//

import SwiftUI

/// The archived-session notice at the foot of a read-only conversation.
///
/// Zero arguments: the screen edges come from the optional shell environment.
/// A test host with no shell keeps the standard 12pt sides and 6pt above the
/// safe area, which is what the narrow-column size checks measure.
struct HistoricalSessionNotice: View {
    /// Keeps the bar on the Apple Design composer's standard footprint: 12pt
    /// beside the screen and 6pt above the home-indicator safe area. Rounded
    /// phones replace these with the concentric resting margin.
    static let horizontalMargin = AppleComposerMetrics.horizontalMargin
    static let bottomMargin = AppleComposerMetrics.bottomPadding
    static let minHeight: CGFloat = 48
    /// The bar's corner radius. The concentric shape may grow it for larger
    /// containers, while the minimum keeps all four corners symmetric when the
    /// bar floats above the display's bottom edge.
    static let cornerRadius: CGFloat = minHeight / 2

    @Environment(ShellLayerContext.self) private var shell: ShellLayerContext?
    @Environment(\.dynamicTypeSize) private var dynamicType
    /// Assumed phone width until the first layout. A focus-style spring never
    /// runs here, so this is written once.
    @State private var containerWidth: CGFloat = 0

    /// Resting footprint only. The notice does not expand with a keyboard.
    static func resolvedFootprint(
        containerWidth: CGFloat,
        compact: Bool,
        bottomSafeArea: CGFloat,
        dynamicType: DynamicTypeSize,
    ) -> AppleComposerFootprint {
        AppleComposerMetrics.footprint(
            containerWidth: containerWidth,
            bottomSafeArea: bottomSafeArea,
            compact: compact,
            focused: false,
            expanded: false,
            dictating: false,
            dynamicType: dynamicType,
        )
    }

    private var footprint: AppleComposerFootprint {
        Self.resolvedFootprint(
            containerWidth: containerWidth > 1 ? containerWidth : 402,
            compact: shell?.compact ?? false,
            bottomSafeArea: shell?.screenInsets?.bottom ?? 0,
            dynamicType: dynamicType,
        )
    }

    var body: some View {
        let footprint = footprint
        let side = footprint.reachesPhysicalBottom ? footprint.horizontalMargin : Self.horizontalMargin
        let bottom = footprint.reachesPhysicalBottom ? footprint.bottomPadding : Self.bottomMargin
        HStack(spacing: 8) {
            Image(systemName: "archivebox")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("This session is archived and is now read-only.")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: Self.minHeight)
        // Resolve against the display's corners, with the resting radius as a
        // floor so a tall Dynamic Type bar never grows square upper corners.
        .glassEffect(
            .regular,
            in: ConcentricRectangle(
                corners: .concentric(minimum: .fixed(Self.cornerRadius)),
                isUniform: true,
            ),
        )
        // A notice has no control to tap; the conversation underneath it keeps
        // receiving drags through the glass.
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("This session is archived and is now read-only."))
        .accessibilityIdentifier("session.historicalStats")
        .padding(.horizontal, side)
        .padding(.bottom, bottom)
        // Rounded phones extend through the container bottom safe area so the
        // 27pt margin is measured from the physical edge and the glass stays
        // inside the hit-test frame. The keyboard region is not ignored.
        .modifier(ApplePhysicalBottomReach(enabled: footprint.reachesPhysicalBottom))
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            guard width > 1, abs(width - containerWidth) > 0.5 else { return }
            containerWidth = width
        }
    }
}

#Preview("Historical session notice") {
    VStack {
        Spacer()
        HistoricalSessionNotice()
    }
    .frame(width: 390, height: 180)
    .background(.black)
}
