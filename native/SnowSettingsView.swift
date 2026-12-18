// Plugin-owned native settings panel. It is an ordinary NSView supplied through
// the same ABI as the SpriteKit scene; the host still owns the window, focus and
// Space behaviour. No WebView, UserDefaults or global event taps are involved.
import AppKit

@MainActor
final class SnowSettingsView: NSView {
    private struct Row {
        let label: NSTextField
        let control: NSControl
        let value: NSTextField?
    }

    private var rows: [Row] = []
    private var titleField: NSTextField!
    private var statusField: NSTextField!
    private var resetButton: NSButton!
    private var closeButton: NSButton!
    private var listenerToken: Int?
    private var updating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        buildUI()
    }

    private func buildUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.10, alpha: 0.96).cgColor

        titleField = text("SnowTale 设置", style: .title)
        addSubview(titleField)

        let flakes = NSSlider(value: 220, minValue: 40, maxValue: 950, target: self,
                              action: #selector(flakesChanged(_:)))
        let wind = NSSlider(value: 0, minValue: -1, maxValue: 1, target: self,
                            action: #selector(windChanged(_:)))
        let alpha = NSSlider(value: 1, minValue: 0.05, maxValue: 1, target: self,
                             action: #selector(alphaChanged(_:)))
        for slider in [flakes, wind, alpha] {
            slider.isContinuous = true
            slider.controlSize = .small
            slider.target = self
        }

        let accumulation = NSButton(checkboxWithTitle: "地面积雪", target: self,
                                    action: #selector(accumulationChanged(_:)))
        let clickThrough = NSButton(checkboxWithTitle: "点击穿透", target: self,
                                    action: #selector(clickThroughChanged(_:)))
        let alwaysOnTop = NSButton(checkboxWithTitle: "窗口置顶", target: self,
                                   action: #selector(alwaysOnTopChanged(_:)))
        let follow = NSPopUpButton(frame: .zero, pullsDown: false)
        follow.addItems(withTitles: ["不跟随", "跟随 Dock", "跟随前台窗口"])
        follow.target = self
        follow.action = #selector(followChanged(_:))
        let space = NSPopUpButton(frame: .zero, pullsDown: false)
        space.addItems(withTitles: ["当前桌面", "所有桌面"])
        space.target = self
        space.action = #selector(spaceChanged(_:))
        let dockScene = NSButton(checkboxWithTitle: "Dock 积雪 / 驯鹿", target: self,
                                 action: #selector(dockSceneChanged(_:)))
        let buddies = NSButton(checkboxWithTitle: "桌面伙伴", target: self,
                               action: #selector(buddiesChanged(_:)))
        let garlands = NSButton(checkboxWithTitle: "顶部彩灯", target: self,
                                action: #selector(garlandsChanged(_:)))
        let flying = NSButton(checkboxWithTitle: "飞过雪橇", target: self,
                              action: #selector(flyingChanged(_:)))
        let impact = NSButton(checkboxWithTitle: "雪球音效", target: self,
                              action: #selector(impactChanged(_:)))

        for checkbox in [accumulation, clickThrough, alwaysOnTop, dockScene, buddies, garlands, flying, impact] {
            checkbox.controlSize = .small
            checkbox.contentTintColor = .white
        }
        for popup in [follow, space] {
            popup.controlSize = .small
        }

        rows = [
            Row(label: text("雪量"), control: flakes, value: text("", style: .value)),
            Row(label: text("风速"), control: wind, value: text("", style: .value)),
            Row(label: text("透明度"), control: alpha, value: text("", style: .value)),
            Row(label: text("场景"), control: accumulation, value: nil),
            Row(label: text("窗口"), control: clickThrough, value: nil),
            Row(label: text("层级"), control: alwaysOnTop, value: nil),
            Row(label: text("桌宠跟随"), control: follow, value: nil),
            Row(label: text("Space"), control: space, value: nil),
            Row(label: text("Dock"), control: dockScene, value: nil),
            Row(label: text("伙伴"), control: buddies, value: nil),
            Row(label: text("彩灯"), control: garlands, value: nil),
            Row(label: text("雪橇"), control: flying, value: nil),
            Row(label: text("音效"), control: impact, value: nil),
        ]
        for row in rows {
            addSubview(row.label)
            addSubview(row.control)
            if let value = row.value { addSubview(value) }
        }

        statusField = text("", style: .status)
        statusField.maximumNumberOfLines = 2
        statusField.lineBreakMode = .byWordWrapping
        addSubview(statusField)

        let reset = NSButton(title: "恢复默认", target: self, action: #selector(resetTapped(_:)))
        let close = NSButton(title: "关闭", target: self, action: #selector(closeTapped(_:)))
        resetButton = reset
        closeButton = close
        for button in [reset, close] {
            button.bezelStyle = .rounded
            button.controlSize = .small
            addSubview(button)
        }

        listenerToken = SnowSettings.shared.addListener { [weak self] settings in
            self?.refresh(from: settings)
        }
        refresh(from: SnowSettings.shared)
        setFrameSize(frame.size)
    }

    /// Called by the ABI destroy path before the view is released.
    func detach() {
        if let listenerToken {
            SnowSettings.shared.removeListener(listenerToken)
            self.listenerToken = nil
        }
    }

    override func layout() {
        super.layout()
        guard !rows.isEmpty else { return }
        let width = bounds.width
        let height = bounds.height
        let pad: CGFloat = 18
        let rowHeight: CGFloat = 28
        let step: CGFloat = 36
        let labelWidth: CGFloat = 76
        let valueWidth: CGFloat = 56

        titleField.frame = NSRect(x: pad, y: height - 38, width: width - 2 * pad, height: 22)
        let firstRow = height - 78
        for (index, row) in rows.enumerated() {
            let y = firstRow - CGFloat(index) * step
            row.label.frame = NSRect(x: pad, y: y, width: labelWidth, height: rowHeight)
            if row.value == nil {
                row.control.frame = NSRect(x: pad + labelWidth + 8, y: y,
                                           width: max(60, width - 2 * pad - labelWidth - 8), height: rowHeight)
            } else {
                row.control.frame = NSRect(x: pad + labelWidth + 4, y: y,
                                           width: max(50, width - 2 * pad - labelWidth - valueWidth - 12),
                                           height: rowHeight)
                row.value?.frame = NSRect(x: width - pad - valueWidth, y: y,
                                          width: valueWidth, height: rowHeight)
            }
        }

        let buttonY: CGFloat = pad + 4
        let statusY = buttonY + 38
        let statusHeight = max(34, firstRow - CGFloat(rows.count) * step - statusY - 10)
        statusField.frame = NSRect(x: pad, y: statusY, width: width - 2 * pad, height: statusHeight)
        let buttonWidth: CGFloat = 84
        resetButton.frame = NSRect(x: width - pad - buttonWidth * 2 - 8, y: buttonY,
                                   width: buttonWidth, height: 26)
        closeButton.frame = NSRect(x: width - pad - buttonWidth, y: buttonY,
                                   width: buttonWidth, height: 26)
    }

    private enum Style { case normal, title, value, status }

    private func text(_ value: String, style: Style = .normal) -> NSTextField {
        let field = NSTextField(labelWithString: value)
        field.isBezeled = false
        field.drawsBackground = false
        field.backgroundColor = .clear
        switch style {
        case .title:
            field.font = .boldSystemFont(ofSize: 15)
            field.textColor = NSColor(calibratedWhite: 1, alpha: 0.95)
        case .value:
            field.font = .systemFont(ofSize: 11)
            field.textColor = NSColor(calibratedRed: 1, green: 0.86, blue: 0.62, alpha: 0.95)
            field.alignment = .right
        case .status:
            field.font = .systemFont(ofSize: 11)
            field.textColor = NSColor(calibratedWhite: 0.78, alpha: 0.92)
        case .normal:
            field.font = .systemFont(ofSize: 12)
            field.textColor = NSColor(calibratedWhite: 0.9, alpha: 0.95)
        }
        return field
    }

    private func refresh(from settings: SnowSettings) {
        updating = true
        rows[0].control.doubleValue = Double(settings.flakes)
        rows[1].control.doubleValue = Double(settings.wind)
        rows[2].control.doubleValue = settings.alpha
        rows[0].value?.stringValue = "\(settings.flakes)"
        rows[1].value?.stringValue = String(format: "%+.2f", settings.wind)
        rows[2].value?.stringValue = String(format: "%.0f%%", settings.alpha * 100)
        (rows[3].control as? NSButton)?.state = settings.accumulation ? .on : .off
        (rows[4].control as? NSButton)?.state = settings.clickThrough ? .on : .off
        (rows[5].control as? NSButton)?.state = settings.alwaysOnTop ? .on : .off
        (rows[6].control as? NSPopUpButton)?.selectItem(at: index(for: settings.follow))
        (rows[7].control as? NSPopUpButton)?.selectItem(at: index(for: settings.spaceBehavior))
        (rows[8].control as? NSButton)?.state = settings.dockScene ? .on : .off
        (rows[9].control as? NSButton)?.state = settings.buddies ? .on : .off
        (rows[10].control as? NSButton)?.state = settings.garlands ? .on : .off
        (rows[11].control as? NSButton)?.state = settings.flyingSleigh ? .on : .off
        (rows[12].control as? NSButton)?.state = settings.impactSound ? .on : .off
        updating = false
        statusField.stringValue = SnowControlBridge.statusText()
    }

    private func index(for target: SnowFollowTarget) -> Int {
        switch target { case .none: return 0; case .dock: return 1; case .frontmost: return 2 }
    }

    private func index(for behavior: SnowSpaceBehavior) -> Int {
        behavior == .desktop ? 0 : 1
    }

    private func apply(_ patch: [String: Any]) {
        guard !updating else { return }
        _ = SnowControlBridge.apply(patch)
        statusField.stringValue = SnowControlBridge.statusText()
    }

    @objc private func flakesChanged(_ sender: NSSlider) {
        apply(["flakes": Int(sender.doubleValue.rounded())])
    }

    @objc private func windChanged(_ sender: NSSlider) {
        apply(["wind": sender.doubleValue])
    }

    @objc private func alphaChanged(_ sender: NSSlider) {
        apply(["alpha": sender.doubleValue])
    }

    @objc private func accumulationChanged(_ sender: NSButton) {
        apply(["accumulation": sender.state == .on])
    }

    @objc private func clickThroughChanged(_ sender: NSButton) {
        apply(["clickThrough": sender.state == .on])
    }

    @objc private func alwaysOnTopChanged(_ sender: NSButton) {
        apply(["alwaysOnTop": sender.state == .on])
    }

    @objc private func followChanged(_ sender: NSPopUpButton) {
        let targets: [SnowFollowTarget] = [.none, .dock, .frontmost]
        guard sender.indexOfSelectedItem >= 0, sender.indexOfSelectedItem < targets.count else { return }
        apply(["follow": targets[sender.indexOfSelectedItem].rawValue])
    }

    @objc private func spaceChanged(_ sender: NSPopUpButton) {
        let modes: [SnowSpaceBehavior] = [.desktop, .all]
        guard sender.indexOfSelectedItem >= 0, sender.indexOfSelectedItem < modes.count else { return }
        apply(["spaceBehavior": modes[sender.indexOfSelectedItem].rawValue])
    }

    @objc private func dockSceneChanged(_ sender: NSButton) {
        apply(["dockScene": sender.state == .on])
    }

    @objc private func buddiesChanged(_ sender: NSButton) {
        apply(["buddies": sender.state == .on])
    }

    @objc private func garlandsChanged(_ sender: NSButton) {
        apply(["garlands": sender.state == .on])
    }

    @objc private func flyingChanged(_ sender: NSButton) {
        apply(["flyingSleigh": sender.state == .on])
    }

    @objc private func impactChanged(_ sender: NSButton) {
        apply(["impactSound": sender.state == .on])
    }

    @objc private func resetTapped(_ sender: NSButton) {
        _ = SnowSettings.shared.reset()
        SnowControlBridge.applyWindowSettings(changed: Set(SnowSettings.shared.snapshot().keys))
        statusField.stringValue = SnowControlBridge.statusText()
    }

    @objc private func closeTapped(_ sender: NSButton) {
        _ = SnowRuntime.requestClose(from: self)
    }
}
