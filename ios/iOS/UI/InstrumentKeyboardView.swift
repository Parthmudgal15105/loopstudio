import SwiftUI
import UIKit

struct InstrumentKeyboardView: UIViewRepresentable {
    let notes: ClosedRange<Int>
    let pressed: Set<UInt8>
    let color: UIColor
    let noteOn: (UInt8, UInt8) -> Void
    let noteOff: (UInt8) -> Void
    func makeUIView(context: Context) -> TouchKeyboard { let view = TouchKeyboard(); configure(view); return view }
    func updateUIView(_ view: TouchKeyboard, context: Context) { configure(view) }
    private func configure(_ view: TouchKeyboard) { view.notes = notes; view.pressed = pressed; view.highlight = color; view.noteOn = noteOn; view.noteOff = noteOff; view.setNeedsLayout() }
}

final class TouchKeyboard: UIView {
    var notes = 48...71
    var pressed: Set<UInt8> = []
    var highlight = UIColor.systemRed
    var noteOn: ((UInt8, UInt8) -> Void)?
    var noteOff: ((UInt8) -> Void)?
    private var owned: [UITouch: Int] = [:]
    private var frames: [Int: CGRect] = [:]
    private var keyViews: [Int: KeyboardAccessibilityKey] = [:]
    private let feedback = UIImpactFeedbackGenerator(style: .light)
    override init(frame: CGRect) { super.init(frame: frame); isMultipleTouchEnabled = true; backgroundColor = .clear }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    // A scroll view would hold each key press back ~150 ms while deciding whether it is a scroll, delaying notes and their recorded times.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        var view = superview
        while let current = view { if let scroll = current as? UIScrollView { scroll.delaysContentTouches = false; break }; view = current.superview }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let whiteNotes = notes.filter { ![1,3,6,8,10].contains($0 % 12) }
        let width = max(44, bounds.width / CGFloat(whiteNotes.count))
        frames.removeAll()
        for (index, note) in whiteNotes.enumerated() { frames[note] = CGRect(x: CGFloat(index) * width, y: 0, width: width, height: bounds.height) }
        for note in notes where [1,3,6,8,10].contains(note % 12) {
            guard let left = frames[note - 1] else { continue }
            frames[note] = CGRect(x: left.maxX - width * 0.32, y: 0, width: width * 0.64, height: bounds.height * 0.61)
        }
        // Keys that left the range after an octave change would otherwise stay on top of the new keys.
        for (note, view) in keyViews where !notes.contains(note) { view.removeFromSuperview(); keyViews[note] = nil }
        for note in notes {
            let button = keyViews[note] ?? {
                let button = KeyboardAccessibilityKey(type: .custom)
                button.activate = { [weak self] in self?.noteOn?(UInt8(note), 90); DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.noteOff?(UInt8(note)) } }
                button.isUserInteractionEnabled = false
                button.isAccessibilityElement = true
                button.accessibilityIdentifier = "key.\(note)"
                button.accessibilityLabel = InstrumentKeyboard.noteName(note, spoken: true)
                button.accessibilityTraits = .button
                addSubview(button); keyViews[note] = button
                return button
            }()
            button.frame = frames[note] ?? .zero
            let black = [1,3,6,8,10].contains(note % 12)
            button.accessibilityValue = pressed.contains(UInt8(note)) ? "Playing" : nil
            button.backgroundColor = pressed.contains(UInt8(note)) ? highlight : (black ? UIColor(white: 0.12, alpha: 1) : .white)
            button.layer.borderColor = UIColor.darkGray.cgColor; button.layer.borderWidth = 0.7
            button.layer.cornerRadius = black ? 5 : 7
            if note % 12 == 0 { button.setTitle(InstrumentKeyboard.noteName(note), for: .normal); button.setTitleColor(black ? .white : .darkGray, for: .normal); button.titleLabel?.font = .systemFont(ofSize: 11); button.contentVerticalAlignment = .bottom; button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 0, bottom: 10, right: 0) }
            if black { bringSubviewToFront(button) }
        }
    }
    override func accessibilityActivate() -> Bool { false }
    private func hit(_ point: CGPoint) -> Int? {
        for note in notes.reversed() where [1,3,6,8,10].contains(note % 12) { if frames[note]?.contains(point) == true { return note } }
        for note in notes where frames[note]?.contains(point) == true { return note }
        return nil
    }
    private func change(_ touch: UITouch, to note: Int?) {
        if let old = owned[touch], old != note { owned.removeValue(forKey: touch); noteOff?(UInt8(old)) }
        guard let note, owned[touch] == nil else { return }
        owned[touch] = note
        let frame = frames[note] ?? bounds
        noteOn?(UInt8(note), InstrumentKeyboard.velocity(position: Double((touch.location(in: self).y - frame.minY) / frame.height)))
        if UserDefaults.standard.object(forKey: "instrumentHaptics") as? Bool != false { feedback.impactOccurred() }
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { for touch in touches { change(touch, to: hit(touch.location(in: self))) } }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { for touch in touches { change(touch, to: hit(touch.location(in: self))) } }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { for touch in touches { change(touch, to: nil) } }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { for touch in touches { change(touch, to: nil) } }
}

private final class KeyboardAccessibilityKey: UIButton {
    var activate: (() -> Void)?
    override func accessibilityActivate() -> Bool { activate?(); return true }
}
