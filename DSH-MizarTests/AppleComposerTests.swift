//
//  AppleComposerTests.swift
//  DSH-MizarTests
//
//  Apple Design composer geometry: the metrics the chrome is built from, the
//  resting / focused / expanded sizes at 320pt and AX5, and a Classic render
//  that stays the tall slab. Glass and the text view are not snapshotted.
//

import SwiftUI
import UIKit
import MizarKit
import Testing
@testable import DSH_Mizar

@MainActor
@Suite("Apple Design composer")
struct AppleComposerTests {
    @Test("resting geometry is a 44pt island, a concentric 34pt send, and 50pt reported height")
    func metrics() {
        #expect(AppleComposerMetrics.island == 44)
        #expect(AppleComposerMetrics.bottomPadding == 6)
        #expect(AppleComposerMetrics.restingHeight == 50)
        #expect(AppleComposerMetrics.horizontalMargin == 12)
        #expect(AppleComposerMetrics.islandGap == 8)
        #expect(AppleComposerMetrics.capsuleCorner == 22)
        #expect(AppleComposerMetrics.sendDiameter == 34)
        #expect(AppleComposerMetrics.sendInset == 5)
        #expect(AppleComposerMetrics.capsuleCorner - AppleComposerMetrics.sendInset == AppleComposerMetrics.sendDiameter / 2)
        #expect(AppleComposerMetrics.railHeight == 32)
        #expect(AppleComposerMetrics.railGap == 8)
        #expect(AppleComposerMetrics.cardRadius == 28)
        #expect(AppleComposerMetrics.listRadius == 22)
        #expect(AppleComposerMetrics.formRadius == 12)
        #expect(AppleComposerMetrics.quietMark == 18)
        #expect(AppleComposerMetrics.fieldVerticalInset > 0)
        #expect(AppleComposerMetrics.island - AppleComposerMetrics.fieldVerticalInset * 2 == 24)
        #expect(
            AppleComposerMetrics.island - AppleComposerMetrics.fieldVerticalInset * 2
                + AppleComposerMetrics.fieldVerticalInset * 2 == AppleComposerMetrics.island,
        )

        let short = CGRect(x: 64, y: 10, width: 280, height: 44)
        let tall = CGRect(x: 64, y: 10, width: 280, height: 120)
        let shortSend = AppleComposerMetrics.sendFrame(in: short)
        let tallSend = AppleComposerMetrics.sendFrame(in: tall)
        #expect(shortSend.size == CGSize(width: 34, height: 34))
        #expect(abs(shortSend.maxX - (short.maxX - 5)) < 0.01)
        #expect(abs(shortSend.maxY - (short.maxY - 5)) < 0.01)
        #expect(abs(tallSend.maxX - (tall.maxX - 5)) < 0.01)
        #expect(abs(tallSend.maxY - (tall.maxY - 5)) < 0.01)
        #expect(abs(tallSend.minY - shortSend.minY) > 70)
    }

    @Test("the resting hint appears at 75 percent; permission has no capsule icon")
    func quietMark() {
        #expect(AppleComposerMetrics.quietMark(contextPercent: 74, permission: nil) == .hidden)
        #expect(AppleComposerMetrics.quietMark(contextPercent: 75, permission: nil) == .context)
        #expect(AppleComposerMetrics.quietMark(contextPercent: nil, permission: "danger-full-access") == .hidden)
        #expect(AppleComposerMetrics.quietMark(contextPercent: 74, permission: "danger-full-access") == .hidden)
        #expect(AppleComposerMetrics.quietMark(contextPercent: 90, permission: "danger-full-access") == .context)
        #expect(AppleComposerMetrics.quietMark(contextPercent: 10, permission: "workspace-write") == .hidden)
        #expect(AppleComposerMetrics.highRiskPermission == "danger-full-access")
    }

    @Test("capsule padding, card clipping, enhance availability and editor gestures hold")
    func polishContracts() throws {
        let chrome = try AppSourceContract.text(at: "DSH-Mizar/Views/Composer/AppleComposerChrome.swift")
        #expect(!chrome.contains("showsQuietPermission"))
        #expect(chrome.contains(".padding(.vertical, footprint.fieldVerticalInset)"))
        #expect(!chrome.contains("if !blankDraft"))
        #expect(chrome.contains("enhance\n"))

        let overlay = try AppSourceContract.text(at: "DSH-Mizar/Views/Composer/AppleComposerMorphOverlay.swift")
        #expect(overlay.contains("ViewThatFits(in: .vertical)"))
        #expect(overlay.contains(".scrollBounceBehavior(.basedOnSize)"))
        #expect(overlay.contains(".clipShape(RoundedRectangle(cornerRadius: AppleComposerMetrics.cardRadius, style: .continuous))"))
        #expect(!overlay.contains("!blankDraft"))
        #expect(overlay.contains("for card in [AppleComposerCard.model, .context, .permission, .enhance]"))
        #expect(overlay.contains("circle: card != .model"))

        let composer = try AppSourceContract.text(at: "DSH-Mizar/Views/ComposerView.swift")
        #expect(composer.contains("AppleComposerMetrics.island - AppleComposerMetrics.fieldVerticalInset * 2"))
        #expect(composer.contains("func scrollViewWillBeginDragging"))
        #expect(composer.contains("shouldRecognizeSimultaneouslyWith"))
        #expect(composer.contains("hold.allowableMovement = 12"))
        #expect(!composer.contains("hold.allowableMovement = 10_000"))
        #expect(composer.contains("guard !blankDraft else { return }"))
        #expect(composer.contains("onUserScroll"))

        let controls = try AppSourceContract.text(at: "DSH-Mizar/Views/Composer/ComposerOnDeviceControls.swift")
        #expect(controls.contains("var isDraftEmpty: Bool = false"))
        #expect(controls.contains("Type a prompt first to improve it."))
        let zh = try AppSourceContract.text(at: "DSH-Mizar/zh-Hans.lproj/Localizable.strings")
        let en = try AppSourceContract.text(at: "DSH-Mizar/en.lproj/Localizable.strings")
        #expect(zh.contains(#""Type a prompt first to improve it." = "输入文字后即可增强提示词。";"#))
        #expect(en.contains(#""Type a prompt first to improve it." = "Type a prompt first to improve it.";"#))
    }

    @Test("a card grows up from its anchor and stays inside the margins")
    func cardFrame() {
        let container = CGRect(x: 0, y: 0, width: 390, height: 844)
        let anchor = CGRect(x: 12, y: 740, width: 44, height: 44)
        let leading = AppleComposerMetrics.cardFrame(
            anchor: anchor,
            container: container,
            safeTop: 59,
            preferredWidth: 300,
            height: 200,
            alignsLeading: true,
        )
        #expect(leading.width == 300)
        #expect(leading.minX == 12)
        #expect(abs(leading.maxY - anchor.maxY) < 0.01)

        let enhance = CGRect(x: 346, y: 748, width: 32, height: 32)
        let trailing = AppleComposerMetrics.cardFrame(
            anchor: enhance,
            container: container,
            safeTop: 59,
            preferredWidth: 300,
            height: 180,
            alignsLeading: false,
        )
        #expect(abs(trailing.maxX - enhance.maxX) < 0.01)
        #expect(trailing.minX >= AppleComposerMetrics.cardMargin)
        #expect(abs(trailing.maxY - enhance.maxY) < 0.01)
    }

    @Test("Apple resting, focused, and dynamic sizes hold at 320pt and at AX5")
    func fittedSizes() {
        let resting = fitted(.appleDesign, width: 390, focused: false, expanded: false)
        #expect(abs(resting.height - AppleComposerMetrics.restingHeight) < 1, "resting \(resting)")
        #expect(resting.width <= 390.5)

        let narrow = fitted(.appleDesign, width: 320, focused: false, expanded: false)
        #expect(abs(narrow.height - AppleComposerMetrics.restingHeight) < 1, "320 resting \(narrow)")
        #expect(narrow.width <= 320.5)

        let focused = fitted(.appleDesign, width: 320, focused: true, expanded: false)
        #expect(focused.height > resting.height + 30, "focused \(focused)")
        #expect(focused.height < 180, "focused \(focused)")
        #expect(focused.width <= 320.5)

        let ax = fitted(
            .appleDesign,
            width: 320,
            focused: true,
            expanded: false,
            dynamicType: .accessibility5,
        )
        #expect(ax.height >= AppleComposerMetrics.restingHeight, "AX5 \(ax)")
        #expect(ax.width <= 320.5)
    }

    @Test("Classic stays the tall slab when Apple Design is the default")
    func classicRegression() {
        let classic = fitted(.classic, width: 390, focused: false, expanded: false)
        #expect(classic.height > 80, "classic \(classic)")
        #expect(classic.height < 160, "classic \(classic)")
    }

    @Test("Classic keeps its popover and keyboard chevron; Apple morphs in place")
    func sourceSplit() throws {
        try AppSourceContract.expectFragments(
            [
                ".mizarPopover",
                "chevron.down",
                "composer.dismissKeyboard",
                ".accessibilityIdentifier(\"composer.field\")",
                "String(localized: \"Ask your agent…\")",
                "String(localized: \"Hold to dictate\")",
            ],
            in: "DSH-Mizar/Views/ComposerView.swift",
            describing: "classic composer",
        )
        let apple = try AppSourceContract.text(at: "DSH-Mizar/Views/Composer/AppleComposerMorphOverlay.swift")
        #expect(apple.contains("GlassEffectContainer(spacing: 0)"))
        #expect(apple.contains(".glassEffectTransition(.matchedGeometry)"))
        #expect(apple.contains("OutsideWindowTouchObserver"))
        #expect(apple.contains("FromBelowTransition"))
        #expect(!apple.contains(".mizarPopover"))
        #expect(!apple.contains("UIHostingController"))
        #expect(!apple.contains("addSubview"))
        #expect(apple.contains(".named(SessionDetailView.space)"))
        let session = try AppSourceContract.text(at: "DSH-Mizar/Views/Conversation/SessionDetailView.swift")
        #expect(session.contains("AppleComposerOverlay(bridge: appleBridge)"))
        let overlay = try #require(session.range(of: "AppleComposerOverlay(bridge: appleBridge)"))
        let drawer = try #require(session.range(of: "ModelDrawer("))
        #expect(overlay.lowerBound < drawer.lowerBound)
        #expect(session.contains("shell.isDragging"))
        #expect(session.contains("appleBridge.onDismiss()"))
    }

    @Test("Apple prominent card buttons keep high contrast ink in Dark Mode")
    func prominentButtonsDarkModeContrast() throws {
        let overlay = try AppSourceContract.text(at: "DSH-Mizar/Views/Composer/AppleComposerMorphOverlay.swift")
        let modelStart = try #require(overlay.range(of: "private struct AppleModelCard"))
        let contextStart = try #require(overlay.range(of: "private struct AppleContextCard"))
        let permissionStart = try #require(overlay.range(of: "private struct ApplePermissionCard"))

        let modelCard = String(overlay[modelStart.lowerBound..<contextStart.lowerBound])
        #expect(modelCard.contains(".buttonStyle(.glassProminent)"))
        #expect(modelCard.contains(".foregroundStyle(Theme.onAccent)"))

        let contextCard = String(overlay[contextStart.lowerBound..<permissionStart.lowerBound])
        #expect(contextCard.contains(".buttonStyle(.glassProminent)"))
        #expect(contextCard.contains(".foregroundStyle(Theme.onAccent)"))
        #expect(contextCard.contains(".tint(Theme.onAccent)"))

        let darkInk = Theme.onAccentUI.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        let lightInk = Theme.onAccentUI.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        var darkWhite: CGFloat = 1
        var lightWhite: CGFloat = 0
        darkInk.getWhite(&darkWhite, alpha: nil)
        lightInk.getWhite(&lightWhite, alpha: nil)
        #expect(darkWhite < 0.2, "Dark mode prominent buttons need dark ink on white accent fill")
        #expect(lightWhite > 0.9, "Light mode prominent buttons need light ink on deep blue accent fill")
    }

    @Test("the rail is right aligned, only + grows leading, and dictation stays in the capsule")
    func appleChromeContracts() throws {
        #expect(AppleComposerCard.commands.alignsLeading)
        #expect(!AppleComposerCard.model.alignsLeading)
        #expect(!AppleComposerCard.context.alignsLeading)
        #expect(!AppleComposerCard.permission.alignsLeading)
        #expect(!AppleComposerCard.enhance.alignsLeading)

        let chrome = try AppSourceContract.text(at: "DSH-Mizar/Views/Composer/AppleComposerChrome.swift")
        #expect(chrome.contains("Spacer(minLength: 0)"))
        #expect(chrome.contains("ViewThatFits(in: .horizontal)"))
        #expect(chrome.contains("ScrollView(.horizontal)"))
        #expect(chrome.contains("defaultScrollAnchor(.trailing)"))
        #expect(chrome.contains("AppleDictationCapsule("))
        #expect(chrome.contains("composer.dictation.strip"))
        #expect(chrome.contains("dictationBlocksField"))
        #expect(!chrome.contains("dictationBar("))
        #expect(!chrome.contains("ComposerDictationStrip("))
        let model = try #require(chrome.range(of: "placeholder(.model"))
        let context = try #require(chrome.range(of: "placeholder(.context"))
        let permission = try #require(chrome.range(of: "placeholder(.permission"))
        let enhance = try #require(chrome.range(of: "enhance\n"))
        #expect(model.lowerBound < context.lowerBound)
        #expect(context.lowerBound < permission.lowerBound)
        #expect(permission.lowerBound < enhance.lowerBound)
        #expect(!chrome.contains("composer.expand"))
        #expect(!chrome.contains("AppleExpandGlyph"))
        #expect(!chrome.contains("AttachmentStrip"))
        #expect(chrome.contains("placeholder(.context, shape: .circle, side: AppleComposerMetrics.railHeight)"))
        #expect(chrome.contains("placeholder(.permission, shape: .circle, side: AppleComposerMetrics.railHeight)"))
        #expect(chrome.contains("ContextRing(percent: percent, size: 15, lineWidth: 2)"))
        #expect(chrome.contains("ApplePermissionGlyph(preset: permissionPreset)"))
        #expect(chrome.contains("Image(systemName: PermissionAppearance.symbol(for: preset))"))
        #expect(!chrome.contains("Text(verbatim: percent.map"))
    }

    @Test("media gallery metrics, adaptive widths, dynamic cap, and SentMediaStore stay contract-stable")
    func mediaMetrics() throws {
        #expect(AppleComposerMetrics.mediaImageRowHeight == 152)
        #expect(AppleComposerMetrics.mediaFileOnlyRowHeight == 80)
        #expect(AppleComposerMetrics.mediaInset == 7)
        #expect(AppleComposerMetrics.mediaCornerRadius == 15)
        #expect(AppleComposerMetrics.mediaSpacing == 8)
        #expect(AppleComposerMetrics.mediaDividerVerticalGap == 6)
        #expect(AppleComposerMetrics.mediaFileCardVerticalWidth == 116)
        #expect(AppleComposerMetrics.mediaFileCardHorizontalWidth == 196)
        #expect(AppleComposerMetrics.mediaRowHeight(hasImage: true) == 152)
        #expect(AppleComposerMetrics.mediaRowHeight(hasImage: false) == 80)
        #expect(AppleComposerMetrics.mediaImageWidth(aspectRatio: 1, visibleWidth: 300) == 152)
        #expect(AppleComposerMetrics.mediaImageWidth(aspectRatio: 0.2, visibleWidth: 300) == 64)
        #expect(AppleComposerMetrics.mediaImageWidth(aspectRatio: 4, visibleWidth: 300) == 252)
        #expect(AppleComposerMetrics.mediaImageWidth(aspectRatio: 4, visibleWidth: 100) == 120)
        #expect(abs(AppleComposerMetrics.maxCapsuleHeight(availableHeight: 700, keyboardVisible: true) - 406) < 0.01)
        #expect(abs(AppleComposerMetrics.maxCapsuleHeight(availableHeight: 700, keyboardVisible: false) - 490) < 0.01)
        #expect(AppleComposerMetrics.maxCapsuleHeight(availableHeight: 100, keyboardVisible: true) == 160)

        let gallery = try AppSourceContract.text(at: "DSH-Mizar/Views/Composer/AppleComposerMediaGallery.swift")
        #expect(gallery.contains("composer.attachment.remove"))
        #expect(gallery.contains("composer.attachment"))
        #expect(gallery.contains("named(SessionDetailView.space)"))
        #expect(gallery.contains("blur(radius: removing && !reduceMotion ? 14 : 0)"))
        #expect(gallery.contains("scaleEffect(removing && !reduceMotion ? 0.78 : 1)"))
        #expect(gallery.contains("mediaDividerVerticalGap"))

        let sent = try AppSourceContract.text(at: "DSH-Mizar/App/SentMediaStore.swift")
        #expect(sent.contains("@discardableResult\n    func record("))
    }

    @Test("the placeholder stays on one line and uses the shortened copy")
    func placeholderContract() throws {
        try AppSourceContract.expectFragments(
            [
                "placeholder.numberOfLines = 1",
                "placeholder.lineBreakMode = .byTruncatingTail",
                "placeholder.adjustsFontSizeToFitWidth = true",
                "placeholder.minimumScaleFactor = 0.78",
            ],
            in: "DSH-Mizar/Views/ComposerView.swift",
            describing: "the Apple Design single-line placeholder",
        )
        let zh = try AppSourceContract.text(at: "DSH-Mizar/zh-Hans.lproj/Localizable.strings")
        let en = try AppSourceContract.text(at: "DSH-Mizar/en.lproj/Localizable.strings")
        #expect(zh.contains(#""Ask your agent…" = "键入或长按语音输入";"#))
        #expect(en.contains(#""Ask your agent…" = "Type or hold to speak";"#))
    }

    @Test("the geometry plate and the solid send circle snapshot without glass")
    func plates() throws {
        _ = try SnapshotHarness.assertSnapshot(
            of: AppleComposerGeometryPlate(mode: .resting),
            named: "AppleComposerPlate-resting",
            size: CGSize(width: 390, height: 50),
        )
        _ = try SnapshotHarness.assertSnapshot(
            of: AppleComposerGeometryPlate(mode: .resting),
            named: "AppleComposerPlate-resting-320",
            size: CGSize(width: 320, height: 50),
        )
        _ = try SnapshotHarness.assertSnapshot(
            of: AppleComposerGeometryPlate(mode: .focused),
            named: "AppleComposerPlate-focused",
            size: CGSize(width: 390, height: 90),
        )
        _ = try SnapshotHarness.assertSnapshot(
            of: AppleComposerGeometryPlate(mode: .expanded),
            named: "AppleComposerPlate-expanded",
            size: CGSize(width: 390, height: 280),
        )
        for mode: AppleComposerSendMode in [.idle, .send, .stop] {
            _ = try SnapshotHarness.assertSnapshot(
                of: AppleComposerSendButton(mode: mode, busy: false, sends: 0, action: {}),
                named: "AppleComposerSend-\(mode)",
                size: CGSize(width: 44, height: 44),
            )
        }
    }

    @Test("morph cards hug their content, fit four permission options, and cap tall overflow")
    func morphCardHeightsHugContentAndFitPermissions() async throws {
        let bridge = AppleComposerBridge()
        bridge.sessionId = "apple-composer-audit"
        bridge.modelLabel = "Claude Sonnet"
        bridge.contextPercent = 42
        bridge.permissionPreset = "workspace-write"
        bridge.attachment = .available
        bridge.enhanceAvailability = .available

        let plainModel = AppModel(conversations: InMemoryConversationCache())
        for card in [AppleComposerCard.commands, .model, .context, .enhance] {
            let width = AppleComposerMetrics.preferredCardWidth(card)
            let size = measureCard(
                card,
                bridge: bridge,
                model: plainModel,
                width: width,
                maxHeight: 360,
                container: CGSize(width: 402, height: 428),
            )
            #expect(size.height > 100, "\(card) height \(size)")
            #expect(size.height < 245, "\(card) height \(size)")
            #expect(size.height < 360, "\(card) must hug content, not stretch to maxHeight: \(size)")
        }

        let catalog = try permissionCatalog()
        let catalogModel = try await seededModel(catalog: catalog)
        let permission = measureCard(
            .permission,
            bridge: bridge,
            model: catalogModel,
            width: 300,
            maxHeight: 360,
            container: CGSize(width: 402, height: 428),
        )
        #expect(permission.height > 200, "4-option permission height \(permission)")
        #expect(permission.height <= 350, "4-option permission must fit without scroll: \(permission)")

        let rows = VStack(spacing: 0) {
            ForEach(0..<12, id: \.self) { index in
                Text("Overflow row \(index)")
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            }
        }
        let overflowHost = UIHostingController(
            rootView: AppleCardHeightCap(maxHeight: 220) {
                ViewThatFits(in: .vertical) {
                    rows.fixedSize(horizontal: false, vertical: true)
                    ScrollView(.vertical) {
                        rows.fixedSize(horizontal: false, vertical: true)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .frame(width: 300, alignment: .topLeading)
            },
        )
        overflowHost.safeAreaRegions = []
        overflowHost.view.backgroundColor = .clear
        let overflow = overflowHost.sizeThatFits(in: CGSize(width: 300, height: 360))
        #expect(overflow.height <= 220.5, "overflow \(overflow)")
        #expect(overflow.height >= 219.5, "overflow \(overflow)")
    }

    @Test("morph overlay layering, rail occlusion, and zero safeTop contract")
    func morphOverlayLayeringAndSafeTopContract() throws {
        let overlay = try AppSourceContract.text(at: "DSH-Mizar/Views/Composer/AppleComposerMorphOverlay.swift")
        let chrome = try AppSourceContract.text(at: "DSH-Mizar/Views/Composer/AppleComposerChrome.swift")
        #expect(overlay.contains(".zIndex(bridge.showingCommands ? 20 : 0)"))
        #expect(overlay.contains(".zIndex(bridge.showingModel ? 20 : 0)"))
        #expect(overlay.contains(".zIndex(bridge.showingContext ? 20 : 0)"))
        #expect(overlay.contains(".zIndex(bridge.showingPermission ? 20 : 0)"))
        #expect(overlay.contains(".zIndex(bridge.showingEnhance ? 20 : 0)"))
        #expect(overlay.contains("bridge.openCard != nil"))
        #expect(overlay.contains("let safeTop: CGFloat = 0"))
        #expect(!overlay.contains("proxy.safeAreaInsets.top"))
        #expect(!overlay.contains(".frame(maxHeight: 360)"))
        #expect(overlay.contains(".ignoresSafeArea(.container, edges: .bottom)"))
        #expect(!overlay.contains(".ignoresSafeArea(.all"))
        #expect(!overlay.contains("TimelineView"))
        #expect(overlay.contains("@ObservationIgnored var cardRect"))
        #expect(!overlay.contains(".blur(radius:"))
        #expect(!chrome.contains(".blur(radius:"))
        #expect(chrome.contains(".animation(nil, value: mode)"))
        #expect(chrome.contains("in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)"))
        #expect(chrome.contains(".opacity(commandsOpen ? 0 : 1)"))
        #expect(chrome.contains(".allowsHitTesting(!commandsOpen)"))
    }

    @Test("concentric resting footprint aligns 27pt edges and 42pt island, expanding to 12pt/44pt on focus")
    func concentricFootprintMatrix() {
        let resting = AppleComposerMetrics.footprint(
            containerWidth: 402,
            bottomSafeArea: 34,
            compact: true,
            focused: false,
        )
        #expect(resting.horizontalMargin == 27)
        #expect(resting.bottomPadding == 27)
        #expect(resting.physicalBottom == 27)
        #expect(resting.island == 42)
        #expect(resting.capsuleCorner == 21)
        #expect(resting.sendInset == 4)
        #expect(resting.fieldVerticalInset == 9)
        #expect(resting.islandGap == 10)
        #expect(resting.reachesPhysicalBottom)
        #expect(resting.capsuleCorner - resting.sendInset == AppleComposerMetrics.sendDiameter / 2)
        #expect(resting.singleLineContentHeight == 24)
        #expect(resting.horizontalMargin + resting.capsuleCorner == 48)

        let focused = AppleComposerMetrics.footprint(
            containerWidth: 402,
            bottomSafeArea: 34,
            compact: true,
            focused: true,
        )
        #expect(focused.horizontalMargin == 12)
        #expect(focused.bottomPadding == 6)
        #expect(focused.island == 44)
        #expect(focused.capsuleCorner == 22)
        #expect(focused.sendInset == 5)
        #expect(focused.fieldVerticalInset == 10)
        #expect(focused.islandGap == 8)
        #expect(!focused.reachesPhysicalBottom)
        #expect(focused.capsuleCorner - focused.sendInset == AppleComposerMetrics.sendDiameter / 2)
        #expect(focused.singleLineContentHeight == 24)

        // Dictation keeps the resting footprint even if focus is set.
        let dictating = AppleComposerMetrics.footprint(
            containerWidth: 402,
            bottomSafeArea: 34,
            compact: true,
            focused: true,
            dictating: true,
        )
        #expect(dictating == resting)

        // Narrow phone, AX5, flat SE, landscape, and iPad fall back cleanly.
        let narrow = AppleComposerMetrics.footprint(
            containerWidth: 320,
            bottomSafeArea: 34,
            compact: true,
            focused: false,
        )
        #expect(narrow.horizontalMargin == 16)
        #expect(narrow.physicalBottom == 27)
        #expect(narrow.island == 42)

        let ax5 = AppleComposerMetrics.footprint(
            containerWidth: 402,
            bottomSafeArea: 34,
            compact: true,
            focused: false,
            dynamicType: .accessibility5,
        )
        #expect(ax5.horizontalMargin == 12)
        #expect(ax5.physicalBottom == 27)

        let se = AppleComposerMetrics.footprint(
            containerWidth: 375,
            bottomSafeArea: 0,
            compact: true,
            focused: false,
        )
        #expect(se.horizontalMargin == 12)
        #expect(se.bottomPadding == 6)
        #expect(se.island == 44)
        #expect(!se.reachesPhysicalBottom)

        let landscape = AppleComposerMetrics.footprint(
            containerWidth: 874,
            bottomSafeArea: 21,
            compact: true,
            focused: false,
        )
        #expect(landscape.horizontalMargin == 12)
        #expect(landscape.island == 44)
        #expect(!landscape.reachesPhysicalBottom)

        let pad = AppleComposerMetrics.footprint(
            containerWidth: 768,
            bottomSafeArea: 34,
            compact: false,
            focused: false,
        )
        #expect(pad.horizontalMargin == 12)
        #expect(pad.island == 44)
        #expect(!pad.reachesPhysicalBottom)

        // Bottom inset: stays 27pt before software keyboard arrives (no 40pt jump,
        // safe for hardware keyboard) and drops to 6pt once keyboard covers safe area.
        #expect(AppleComposerMetrics.layoutBottomInset(
            footprint: resting,
            sharesPhysicalEdge: true,
            keyboardCoversSafeArea: false,
        ) == 27)
        #expect(AppleComposerMetrics.layoutBottomInset(
            footprint: focused,
            sharesPhysicalEdge: true,
            keyboardCoversSafeArea: false,
        ) == 27)
        #expect(AppleComposerMetrics.layoutBottomInset(
            footprint: focused,
            sharesPhysicalEdge: true,
            keyboardCoversSafeArea: true,
        ) == 6)
        #expect(AppleComposerMetrics.layoutBottomInset(
            footprint: se,
            sharesPhysicalEdge: false,
            keyboardCoversSafeArea: false,
        ) == 6)

        // Scroll overlap subtracts the submerged 34pt inset only while no keyboard is up.
        #expect(AppleComposerMetrics.scrollOverlap(
            measuredHeight: 69,
            bottomSafeArea: 34,
            sharesPhysicalEdge: true,
            keyboardCoversSafeArea: false,
        ) == 35)
        #expect(AppleComposerMetrics.scrollOverlap(
            measuredHeight: 90,
            bottomSafeArea: 34,
            sharesPhysicalEdge: true,
            keyboardCoversSafeArea: true,
        ) == 90)
        // Anchors hand off on demand only for the actively morphing card so
        // `+` and rail pills stay inside AppleComposerChrome during keyboard
        // rise/fall and drawer swipes; hiding the rail clears stale rail frames.
        let anchors = AppleComposerAnchorStore()
        anchors.overlayReady = true
        anchors.updateFrame(.commands, CGRect(x: 27, y: 805, width: 42, height: 42))
        anchors.updateFrame(.model, CGRect(x: 180, y: 480, width: 96, height: 32))
        anchors.updateFrame(.context, CGRect(x: 282, y: 480, width: 32, height: 32))
        #expect(!anchors.handedOff(.commands))
        #expect(!anchors.handedOff(.model))
        anchors.morphingCard = .commands
        #expect(anchors.handedOff(.commands))
        #expect(!anchors.handedOff(.model))
        anchors.clearRailFrames()
        #expect(anchors.frames[.commands] != nil)
        #expect(anchors.frames[.model] == nil)
        #expect(anchors.frames[.context] == nil)

        // SidebarGlyph folds `=` -> `<` without crossing left/right endpoints
        // through `>` at intermediate progress values.
        let midPath = SidebarGlyph(progress: 0.5).path(in: CGRect(x: 0, y: 0, width: 20, height: 16))
        var points: [CGPoint] = []
        midPath.forEach { element in
            switch element {
            case .move(let p), .line(let p): points.append(p)
            default: break
            }
        }
        #expect(points.count == 4)
        #expect(points[0].x < points[1].x, "upper stroke must keep left endpoint left of right endpoint")
        #expect(points[2].x < points[3].x, "lower stroke must keep left endpoint left of right endpoint")
        #expect(points[0].y > points[1].y, "upper stroke must point left (<), never right (>)")
        #expect(points[2].y < points[3].y, "lower stroke must point left (<), never right (>)")
    }

    @Test("env-gated concentric composer audit renders resting, focused, and historical full-screen frames")
    func renderConcentricComposerAuditIfRequested() async throws {
        guard let directory = ProcessInfo.processInfo.environment["MIZAR_CONCENTRIC_COMPOSER_AUDIT_DIR"],
              !directory.isEmpty else { return }
        let output = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let size = CGSize(width: 402, height: 874)
        let model = AppModel(conversations: InMemoryConversationCache())
        let layers = ShellLayerContext()
        layers.compact = true
        layers.screenInsets = EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0)

        let specs: [(String, UIUserInterfaceStyle, Bool, Bool)] = [
            ("01-resting-light.png", .light, false, false),
            ("02-resting-dark.png", .dark, false, false),
            ("03-focused-light.png", .light, true, false),
            ("04-focused-dark.png", .dark, true, false),
            ("05-historical-light.png", .light, false, true),
            ("06-historical-dark.png", .dark, false, true),
        ]

        for (file, style, focused, historical) in specs {
            let auditBridge = AppleComposerBridge()
            let root = ConcentricAuditPhoneScene(
                model: model,
                layers: layers,
                bridge: auditBridge,
                focused: focused,
                historical: historical,
            )
            try await writeAuditPNG(
                root,
                size: size,
                style: style,
                settleMilliseconds: 420,
                to: output.appendingPathComponent(file),
            )
            if !historical {
                let cmd = try #require(auditBridge.anchors.frames[.commands])
                #expect(abs(cmd.minX - (focused ? 12 : 27)) < 1)
                #expect(abs(cmd.width - (focused ? 44 : 42)) < 1)
                #expect(!auditBridge.anchors.handedOff(.commands))
            }
        }
    }

    @Test("env-gated visual audit renders every morph card and the + overlay")
    func renderMorphCardAuditIfRequested() async throws {
        guard let directory = ProcessInfo.processInfo.environment["MIZAR_MORPH_AUDIT_DIR"],
              !directory.isEmpty else { return }
        let output = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let bridge = AppleComposerBridge()
        bridge.sessionId = "apple-composer-audit"
        bridge.modelLabel = "Claude Sonnet"
        bridge.contextPercent = 42
        bridge.permissionPreset = "workspace-write"
        bridge.attachment = .available
        bridge.enhanceAvailability = .available

        let catalog = try permissionCatalog()
        let model = try await seededModel(catalog: catalog)
        let canvas = CGSize(width: 390, height: 420)

        let files: [(String, AppleComposerCard)] = [
            ("01-commands.png", .commands),
            ("02-model.png", .model),
            ("03-context.png", .context),
            ("04-permission-4opts.png", .permission),
            ("05-enhance.png", .enhance),
        ]
        for (name, card) in files {
            let root = ZStack(alignment: .topLeading) {
                Color(red: 0.09, green: 0.09, blue: 0.11)
                AppleComposerCardPreview(
                    card: card,
                    bridge: bridge,
                    maxHeight: 360,
                    width: AppleComposerMetrics.preferredCardWidth(card),
                )
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.28), lineWidth: 1),
                )
            }
            .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
            .environment(model)
            try await writeAuditPNG(root, size: canvas, to: output.appendingPathComponent(name))
        }

        let overlayBridge = AppleComposerBridge()
        overlayBridge.sessionId = "apple-composer-audit"
        overlayBridge.showsRail = true
        overlayBridge.showingCommands = true
        overlayBridge.modelLabel = "Claude Sonnet"
        overlayBridge.contextPercent = 42
        overlayBridge.permissionPreset = "workspace-write"
        overlayBridge.permissionTitle = "Workspace write"
        overlayBridge.attachment = .available
        overlayBridge.enhanceAvailability = .available
        overlayBridge.anchors.frames[.commands] = CGRect(x: 12, y: 372, width: 44, height: 44)
        overlayBridge.anchors.frames[.model] = CGRect(x: 168, y: 332, width: 96, height: 32)
        overlayBridge.anchors.frames[.context] = CGRect(x: 270, y: 332, width: 32, height: 32)
        overlayBridge.anchors.frames[.permission] = CGRect(x: 308, y: 332, width: 32, height: 32)
        overlayBridge.anchors.frames[.enhance] = CGRect(x: 346, y: 332, width: 32, height: 32)
        let overlaySize = CGSize(width: 390, height: 428)
        let overlayRoot = ZStack {
            Color(red: 0.09, green: 0.09, blue: 0.11)
            AppleComposerOverlay(bridge: overlayBridge)
        }
        .frame(width: overlaySize.width, height: overlaySize.height)
        .environment(model)
        try await writeAuditPNG(
            overlayRoot,
            size: overlaySize,
            to: output.appendingPathComponent("06-overlay-commands-with-rail.png"),
        )
    }

    private func permissionCatalog() throws -> PermissionCatalog {
        let json = """
        {
          "options": [
            {"value": "read-only", "name": "Read only", "description": "Can look at the workspace, but cannot change it."},
            {"value": "workspace-write", "name": "Workspace write", "description": "Can change files inside the workspace."},
            {"value": "danger-full-access", "name": "Full access", "description": "Can run commands and change files anywhere on this computer."},
            {"value": "auto", "name": "Auto approve", "description": "Reviews and approves its own steps, and asks only when a decision needs you."}
          ],
          "defaults": [],
          "defaultPreset": "read-only"
        }
        """
        return try JSONDecoder().decode(PermissionCatalog.self, from: Data(json.utf8))
    }

    private func seededModel(catalog: PermissionCatalog) async throws -> AppModel {
        let model = AppModel(conversations: InMemoryConversationCache())
        let agent = try #require(RemoteAgentScope.selfHosted(
            origin: "https://relay.example",
            hostId: "apple-composer-audit",
            agentId: "claude-cli",
        ))
        let scope = RemoteSessionScope(agent: agent, sessionId: "apple-composer-audit")
        await model.sessionSettings.focus(scope: scope, permissionCatalog: catalog)
        return model
    }

    private func measureCard(
        _ card: AppleComposerCard,
        bridge: AppleComposerBridge,
        model: AppModel,
        width: CGFloat,
        maxHeight: CGFloat,
        container: CGSize,
    ) -> CGSize {
        let host = UIHostingController(
            rootView: AppleComposerCardPreview(
                card: card,
                bridge: bridge,
                maxHeight: maxHeight,
                width: width,
            )
            .environment(model),
        )
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        return host.sizeThatFits(in: container)
    }

    private func writeAuditPNG<V: View>(
        _ view: V,
        size: CGSize,
        style: UIUserInterfaceStyle = .dark,
        settleMilliseconds: Int = 200,
        to url: URL,
    ) async throws {
        let controller = UIHostingController(rootView: view)
        controller.overrideUserInterfaceStyle = style
        controller.safeAreaRegions = []
        controller.view.backgroundColor = .clear
        controller.view.frame = CGRect(origin: .zero, size: size)
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
        } else {
            window = UIWindow(frame: CGRect(origin: .zero, size: size))
        }
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = style
        window.backgroundColor = style == .light ? .systemBackground : .black
        window.rootViewController = controller
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await Task.sleep(for: .milliseconds(settleMilliseconds))
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 3
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        guard let data = image.pngData() else {
            throw AppSourceContract.ContractFailure(
                description: "Could not encode audit PNG \(url.lastPathComponent)",
            )
        }
        try data.write(to: url, options: .atomic)
    }

    private func fitted(
        _ style: ComposerStyle,
        width: CGFloat,
        focused: Bool,
        expanded: Bool,
        dynamicType: DynamicTypeSize = .large,
        proposal: CGFloat = 400,
    ) -> CGSize {
        let host = UIHostingController(
            rootView: AppleComposerFitHost(
                style: style,
                focused: focused,
                expanded: expanded,
                dynamicType: dynamicType,
            ),
        )
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        return host.sizeThatFits(in: CGSize(width: width, height: proposal))
    }
}

private struct AppleComposerFitHost: View {
    var style: ComposerStyle
    var focused: Bool
    var expanded: Bool
    var dynamicType: DynamicTypeSize
    @State private var text = ""
    @State private var focus: Bool
    @State private var expand: Bool
    @State private var model = AppModel()
    @State private var onDevice = ComposerOnDeviceInput()

    init(style: ComposerStyle, focused: Bool, expanded: Bool, dynamicType: DynamicTypeSize) {
        self.style = style
        self.focused = focused
        self.expanded = expanded
        self.dynamicType = dynamicType
        _focus = State(initialValue: focused)
        _expand = State(initialValue: expanded)
    }

    var body: some View {
        ComposerView(
            sessionId: "apple-composer-fit",
            stats: nil,
            text: $text,
            focused: $focus,
            expanded: $expand,
            showingModel: .constant(false),
            showingContext: .constant(false),
            showingCommands: .constant(false),
            showingEnhance: .constant(false),
            showingPermission: .constant(false),
            onDevice: onDevice,
            onSent: { _ in },
        )
        .environment(model)
        .environment(\.composerStyleOverride, style)
        .environment(\.dynamicTypeSize, dynamicType)
        .frame(maxWidth: .infinity, maxHeight: expanded ? .infinity : nil, alignment: .top)
        .transaction { $0.disablesAnimations = true }
    }
}

/// Mirrors `ShellLayer` + `SessionDetailView`'s real safe-area stack on a
/// 402×874 rounded iPhone so visual audits verify exact physical bottom
/// penetration, concentric corners, and keyboard lifting.
private struct ConcentricAuditPhoneScene: View {
    let model: AppModel
    let layers: ShellLayerContext
    let bridge: AppleComposerBridge
    let focused: Bool
    let historical: Bool

    @State private var text = ""
    @State private var isFocused: Bool
    @State private var expanded = false
    @State private var showingModel = false
    @State private var showingContext = false
    @State private var showingCommands = false
    @State private var showingEnhance = false
    @State private var showingPermission = false
    @State private var onDevice = ComposerOnDeviceInput()

    init(model: AppModel, layers: ShellLayerContext, bridge: AppleComposerBridge, focused: Bool, historical: Bool) {
        self.model = model
        self.layers = layers
        self.bridge = bridge
        self.focused = focused
        self.historical = historical
        _isFocused = State(initialValue: focused)
    }

    var body: some View {
        let keyboardHeight: CGFloat = focused ? 302 : 0
        ZStack(alignment: .bottom) {
            // Replicate ShellLayer's `.safeAreaPadding(screenInsets)` plus
            // optional keyboard lift so `.ignoresSafeArea(.container, edges: .bottom)`
            // is tested against the exact real safe-area architecture.
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("PraxisCS2 端侧模型计划")
                            .font(.headline)
                        Text("另外 README 顶部加了一行索引指向它。")
                            .font(.body)
                        Text("目前唯一没完成的是 Linux (100.64.0.3) 接入——等你切到 Linux 跑那段脚本就能补齐，我到时候把 IP 和别名补进文档。")
                            .font(.body)
                        Spacer(minLength: 420)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.top, 24)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    ZStack(alignment: .bottom) {
                        if historical {
                            HistoricalSessionNotice()
                        } else {
                            ComposerView(
                                sessionId: "concentric-audit",
                                stats: nil,
                                text: $text,
                                focused: $isFocused,
                                expanded: $expanded,
                                showingModel: $showingModel,
                                showingContext: $showingContext,
                                showingCommands: $showingCommands,
                                showingEnhance: $showingEnhance,
                                showingPermission: $showingPermission,
                                onDevice: onDevice,
                                appleBridge: bridge,
                                onSent: { _ in },
                            )
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(ApplePhysicalBottomReach(enabled: true))
                }
                .overlay {
                    if !historical {
                        AppleComposerOverlay(bridge: bridge)
                    }
                }
                .coordinateSpace(.named(SessionDetailView.space))
                .safeAreaPadding(EdgeInsets(
                    top: 62,
                    leading: 0,
                    bottom: focused ? 0 : 34,
                    trailing: 0,
                ))
                if keyboardHeight > 0 {
                    Rectangle()
                        .fill(Color(.secondarySystemBackground))
                        .overlay(alignment: .top) {
                            Divider()
                        }
                        .overlay {
                            Text("Keyboard")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(height: keyboardHeight)
                }
            }
            // Hardware display corner guide (55pt continuous) and Home Indicator
            // reference bar (134×5pt, 8pt from physical bottom).
            RoundedRectangle(cornerRadius: 55, style: .continuous)
                .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                .allowsHitTesting(false)
            Capsule()
                .fill(Color.primary.opacity(0.32))
                .frame(width: 134, height: 5)
                .padding(.bottom, 8)
                .allowsHitTesting(false)
        }
        .frame(width: 402, height: 874)
        .background(Color(.systemBackground))
        .environment(model)
        .environment(layers)
        .environment(\.composerStyleOverride, .appleDesign)
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        .onAppear {
            bridge.keyboardCoversSafeArea = focused
            bridge.modelLabel = "DeepSeek V4.1"
            bridge.contextPercent = 42
            bridge.permissionTitle = "Auto"
        }
    }
}
