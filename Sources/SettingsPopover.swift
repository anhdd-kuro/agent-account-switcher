import AppKit

final class SettingsPopoverContent: NSViewController {
    private let form: FlippedContainerView
    private let errorLabel: NSTextField
    private let footer: NSView
    private let footerY: CGFloat
    private let submit: () -> String?
    var close: (() -> Void)?
    var resize: ((NSSize) -> Void)?

    init(title: String, width: CGFloat, rows: [NSView], primary: String?, cancel: String,
         extra: (title: String, run: () -> Void)?, destructive: Bool, theme: PanelTheme,
         submit: @escaping () -> String?) {
        let form = FlippedContainerView(frame: NSRect(x: 0, y: 0, width: width, height: 0))
        self.form = form
        self.submit = submit
        errorLabel = NSTextField(wrappingLabelWithString: "")
        errorLabel.font = .systemFont(ofSize: 11)
        errorLabel.textColor = theme.text(.red)
        errorLabel.isHidden = true
        footer = FlippedContainerView(frame: NSRect(x: 0, y: 0, width: width, height: 28))
        let heading = makeLabel(title, size: 13, weight: .semibold, color: theme.primaryText)
        var y = form.place(heading, x: 14, y: 12, width: width - 28).maxY + 10
        for row in rows {
            form.place(row, x: 14, y: y)
            y += row.frame.height + 8
        }
        footerY = y
        super.init(nibName: nil, bundle: nil)
        view = form
        form.addSubview(errorLabel)
        form.addSubview(footer)

        var trailing = width - 14
        if let primary {
            let button = GlassButton(title: primary, style: destructive ? .text(theme.text(.red)) : .primary, theme: theme) { [weak self] in
                self?.performSubmit()
            }
            if !destructive { button.keyEquivalent = "\r" }
            trailing -= button.frame.width
            footer.place(button, x: trailing, y: 0)
            trailing -= 8
        }
        let dismiss = GlassButton(title: cancel, style: .secondary, theme: theme) { [weak self] in self?.close?() }
        dismiss.keyEquivalent = "\u{1b}"
        footer.place(dismiss, x: trailing - dismiss.frame.width, y: 0)
        if let extra {
            let button = GlassButton(title: extra.title, style: .text(theme.secondaryText), theme: theme) { [weak self] in
                self?.view.window?.makeFirstResponder(nil)
                extra.run()
            }
            footer.place(button, x: 14, y: 0)
        }
        layoutFooter(at: footerY)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func performSubmit() {
        view.window?.makeFirstResponder(nil)
        guard let error = submit() else {
            close?()
            return
        }
        let width = form.bounds.width - 28
        errorLabel.stringValue = error
        let height = ceil(errorLabel.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 300)).height ?? 18)
        errorLabel.isHidden = false
        form.place(errorLabel, x: 14, y: footerY, width: width, height: height)
        layoutFooter(at: errorLabel.frame.maxY + 6)
        NSAccessibility.post(element: errorLabel, notification: .layoutChanged)
    }

    private func layoutFooter(at y: CGFloat) {
        footer.frame.origin.y = y
        form.setFrameSize(NSSize(width: form.frame.width, height: footer.frame.maxY + 12))
        preferredContentSize = form.frame.size
        resize?(form.frame.size)
    }
}
