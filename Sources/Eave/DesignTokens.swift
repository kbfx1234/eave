import SwiftUI

enum ObsidianPaper {
    static let shellBackground = Color(red: 0.035, green: 0.035, blue: 0.043)
    static let shellBorder = Color.white.opacity(0.08)
    static let shellControlFill = Color(red: 0.957, green: 0.957, blue: 0.941).opacity(0.09)
    static let shellTextPrimary = Color(red: 0.957, green: 0.957, blue: 0.941)
    static let shellTextMuted = shellTextPrimary.opacity(0.50)

    static let paperPrimary = Color(red: 0.957, green: 0.957, blue: 0.941)
    static let paperSecondary = Color(red: 0.918, green: 0.918, blue: 0.894)
    static let paperInset = Color(red: 0.902, green: 0.902, blue: 0.875)
    static let paperHairline = inkPrimary.opacity(0.10)

    static let inkPrimary = Color(red: 0.078, green: 0.078, blue: 0.086)
    static let inkSecondary = Color(red: 0.322, green: 0.322, blue: 0.357)
    static let inkMuted = Color(red: 0.541, green: 0.541, blue: 0.576)

    static let signalOrange = Color(red: 0.910, green: 0.365, blue: 0.016)
    static let signalInk = Color(red: 0.55, green: 0.22, blue: 0.025)
    static let precisionBlue = Color(red: 0.145, green: 0.388, blue: 0.922)
    static let statusGreen = Color(red: 0.082, green: 0.502, blue: 0.239)
    static let dangerRed = Color(red: 0.863, green: 0.149, blue: 0.149)

    static let shellBottomRadius: CGFloat = 24
    static let cardRadius: CGFloat = 16
    static let insetBoxRadius: CGFloat = 9
    static let buttonRadius: CGFloat = 9
    static let spaceXS: CGFloat = 4
    static let spaceSM: CGFloat = 8
    static let spaceMD: CGFloat = 12
    static let spaceLG: CGFloat = 16

    static let hero = Font.system(size: 22, weight: .bold)
    static let title = Font.system(size: 12.5, weight: .semibold)
    static let header = Font.system(size: 12, weight: .semibold)
    static let body = Font.system(size: 11.5)
    static let label = Font.system(size: 10, weight: .semibold)
    static let timestamp = Font.system(size: 9.5, weight: .medium)
    static let code = Font.system(size: 10.5, design: .monospaced)
    static let panelWidth: CGFloat = 420
    static let widePanelWidth: CGFloat = 500
    static let headerHeight: CGFloat = 40

    static func tabMotion(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.12) : .snappy(duration: 0.18)
    }
}

extension View {
    func paperCard(_ fill: Color = ObsidianPaper.paperPrimary) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: ObsidianPaper.cardRadius, style: .continuous))
    }

    func paperInset() -> some View {
        let shape = RoundedRectangle(cornerRadius: ObsidianPaper.insetBoxRadius, style: .continuous)
        return background(ObsidianPaper.paperInset, in: shape)
            .overlay {
                shape.strokeBorder(ObsidianPaper.paperHairline, lineWidth: 1).allowsHitTesting(false)
            }
    }

    func commandPreview(highRisk: Bool) -> some View {
        paperInset()
            .overlay(alignment: .leading) {
                if highRisk {
                    Rectangle()
                        .fill(ObsidianPaper.dangerRed)
                        .frame(width: 3)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: ObsidianPaper.insetBoxRadius, style: .continuous))
    }

    func questionOption(selected: Bool, hovering: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: ObsidianPaper.buttonRadius, style: .continuous)
        let border = selected ? ObsidianPaper.inkPrimary : ObsidianPaper.inkPrimary.opacity(hovering ? 0.25 : 0)
        return background(ObsidianPaper.paperInset, in: shape)
            .overlay { shape.strokeBorder(border, lineWidth: selected ? 1.5 : 1).allowsHitTesting(false) }
    }
}
