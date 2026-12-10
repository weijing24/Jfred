import Testing
@testable import JfredCore

@Suite struct WorkflowAppearanceTests {
    @Test func builtInDarkThemesStayDarkEvenWhenTheSystemIsLight() {
        for id in WorkflowAppearance.darkThemeIDs {
            #expect(WorkflowAppearance.isDark(themeID: id, customThemes: [], systemIsDark: false), "\(id)")
        }
    }

    @Test func builtInLightThemesStayLightEvenWhenTheSystemIsDark() {
        for id in WorkflowAppearance.lightThemeIDs {
            #expect(!WorkflowAppearance.isDark(themeID: id, customThemes: [], systemIsDark: true), "\(id)")
        }
    }

    @Test func legacyAliasesMatchTheBuiltInSets() {
        #expect(WorkflowAppearance.darkThemeIDs.contains("jfred-dark"))
        #expect(WorkflowAppearance.darkThemeIDs.contains("modern-dark"))
        #expect(WorkflowAppearance.darkThemeIDs.contains("macos-dark"))
        #expect(WorkflowAppearance.darkThemeIDs.contains("frosty"))
        #expect(WorkflowAppearance.darkThemeIDs.contains("avenir"))
        #expect(WorkflowAppearance.lightThemeIDs.contains("jfred"))
        #expect(WorkflowAppearance.lightThemeIDs.contains("modern"))
        #expect(WorkflowAppearance.lightThemeIDs.contains("classic"))
        #expect(WorkflowAppearance.lightThemeIDs.contains("macos"))
        #expect(WorkflowAppearance.lightThemeIDs.contains("contrast"))
    }

    @Test func systemAndDefaultFollowTheSuppliedScheme() {
        #expect(WorkflowAppearance.isDark(themeID: "system", customThemes: [], systemIsDark: true))
        #expect(!WorkflowAppearance.isDark(themeID: "system", customThemes: [], systemIsDark: false))
        #expect(WorkflowAppearance.isDark(themeID: "default", customThemes: [], systemIsDark: true))
        #expect(!WorkflowAppearance.isDark(themeID: "default", customThemes: [], systemIsDark: false))
    }

    @Test func unknownThemeIDsAreLight() {
        #expect(!WorkflowAppearance.isDark(themeID: "no-such-theme", customThemes: [], systemIsDark: true))
    }

    @Test func appleInterfaceStyleOutranksTheEffectiveAppearance() {
        #expect(WorkflowAppearance.systemIsDark(appleInterfaceStyle: "Dark", effectiveAppearanceIsDark: false))
        #expect(WorkflowAppearance.systemIsDark(appleInterfaceStyle: "dark", effectiveAppearanceIsDark: false))
        #expect(!WorkflowAppearance.systemIsDark(appleInterfaceStyle: "Light", effectiveAppearanceIsDark: true))
        #expect(WorkflowAppearance.systemIsDark(appleInterfaceStyle: nil, effectiveAppearanceIsDark: true))
        #expect(!WorkflowAppearance.systemIsDark(appleInterfaceStyle: nil, effectiveAppearanceIsDark: false))
        #expect(!WorkflowAppearance.systemIsDark(appleInterfaceStyle: "   ", effectiveAppearanceIsDark: false))
    }

    @Test func customThemeUsesBackgroundLuminance() {
        let dark = CustomTheme(id: "ink", name: "Ink", background: "#1D1D1F")
        let light = CustomTheme(id: "paper", name: "Paper", background: "#F7F7F5")
        let boundary = CustomTheme(id: "mid", name: "Mid", background: "#808080")
        let justDark = CustomTheme(id: "shade", name: "Shade", background: "#7F7F7F")
        #expect(WorkflowAppearance.isDark(themeID: "ink", customThemes: [dark], systemIsDark: false))
        #expect(!WorkflowAppearance.isDark(themeID: "paper", customThemes: [light], systemIsDark: true))
        #expect(!WorkflowAppearance.isDark(themeID: "mid", customThemes: [boundary], systemIsDark: true))
        #expect(WorkflowAppearance.isDark(themeID: "shade", customThemes: [justDark], systemIsDark: false))
        #expect(WorkflowAppearance.isDark(themeID: "system", customThemes: [dark], systemIsDark: false) == false)
    }

    @Test func perceivedLuminanceParsesShortAndLongHex() {
        #expect(WorkflowAppearance.perceivedLuminance(hex: "#000") == 0)
        let whiteShort = WorkflowAppearance.perceivedLuminance(hex: "#FFF")
        let whiteLong = WorkflowAppearance.perceivedLuminance(hex: "#FFFFFF")
        #expect(whiteShort != nil && abs(whiteShort! - 1) < 0.000_001)
        #expect(whiteLong != nil && abs(whiteLong! - 1) < 0.000_001)
        #expect(!WorkflowAppearance.isDarkBackground("#FFF"))
        #expect(!WorkflowAppearance.isDarkBackground("#FFFFFF"))
        let opaque = WorkflowAppearance.perceivedLuminance(hex: "#1D1D1FFF")
        let plain = WorkflowAppearance.perceivedLuminance(hex: "1D1D1F")
        #expect(opaque == plain)
        #expect(opaque != nil && opaque! < 0.5)
        #expect(WorkflowAppearance.perceivedLuminance(hex: "nope") == nil)
        #expect(!WorkflowAppearance.isDarkBackground("not-a-color"))
    }

    @Test func nodeCornerRoles() {
        for kind in [WorkflowObjectKind.keyword, .scriptFilter, .listFilter, .fileFilter, .hotkey, .universalAction, .externalTriggerInput] {
            #expect(WorkflowNodeCorners.role(for: kind) == .triggerInput)
        }
        for kind in [WorkflowObjectKind.clipboard, .largeType, .notification, .playSound, .speak, .writeFile, .externalTrigger, .dispatchKeyCombo] {
            #expect(WorkflowNodeCorners.role(for: kind) == .output)
        }
        #expect(WorkflowNodeCorners.role(for: .argument) == .argument)
        #expect(WorkflowNodeCorners.role(for: .runScript) == .middle)
        #expect(WorkflowNodeCorners.role(for: .unknown) == .middle)
        #expect(WorkflowNodeCorners.role(for: .automationTask) == .middle)
    }

    @Test func nodeCornerRadiiFollowScale() {
        let trigger = WorkflowNodeCorners.radii(for: .keyword, scale: 2)
        #expect(trigger.topLeading == 36)
        #expect(trigger.bottomLeading == 36)
        #expect(trigger.topTrailing == 14)
        #expect(trigger.bottomTrailing == 14)

        let output = WorkflowNodeCorners.radii(for: .clipboard, scale: 1)
        #expect(output.topLeading == 7)
        #expect(output.topTrailing == 18)

        let middle = WorkflowNodeCorners.radii(for: .runScript, scale: 1)
        #expect(middle.topLeading == 10)
        #expect(middle.topTrailing == 10)
        #expect(middle.bottomLeading == 10)
        #expect(middle.bottomTrailing == 10)

        let argument = WorkflowNodeCorners.radii(for: .argument, scale: 1.5)
        #expect(argument.topLeading == 9)
        #expect(argument.bottomTrailing == 9)

        let unknown = WorkflowNodeCorners.radii(for: .unknown, scale: 1)
        #expect(unknown.topLeading == 10)
        #expect(unknown.topTrailing == 10)
    }
}
