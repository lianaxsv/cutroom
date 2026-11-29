import Foundation
@testable import Cutroom

/// A hand-written project with one of every kind of cut at known times, laid over the sample video.
enum Fixture {
    static func project() -> Project {
        func speech(_ id: String, _ a: Double, _ b: Double, _ text: String) -> Segment { Segment(id: id, start: a, end: b, text: text, kind: nil) }
        func cut(_ id: String, _ kind: CutKind, _ a: Double, _ b: Double, _ text: String = "") -> Segment { Segment(id: id, start: a, end: b, text: text, kind: kind) }
        let beats: [Beat] = [
            Beat(id: "hook", title: "Hook", segments: [
                speech("hook-0", 0, 5, "Most people don’t know what a cup of coffee is actually doing to their brain.")
            ]),
            Beat(id: "adenosine", title: "Adenosine", segments: [
                speech("adenosine-0", 5, 7.9, "Your brain produces a molecule called adenosine that builds up over time,"),
                speech("adenosine-1", 7.9, 10.4, "binds the receptors, and slows down your nerve cells."),
                cut("adenosine-2", .pause, 10.4, 10.7),
                speech("adenosine-3", 10.7, 12, "That’s what makes you feel tired.")
            ]),
            Beat(id: "block", title: "Blocking the signal", segments: [
                speech("block-0", 12, 13.9, "Caffeine is structurally similar to adenosine,"),
                cut("block-1", .filler, 13.9, 14.15, "um,"),
                speech("block-2", 14.15, 18, "similar enough that it binds to the same receptors but doesn’t activate them. It blocks the signal."),
                cut("block-3", .retake, 18, 18.25, "Your brain keeps—"),
                speech("block-4", 18.25, 20.2, "Your brain keeps producing adenosine, but you stop feeling it."),
                cut("block-5", .pause, 20.2, 20.8),
                speech("block-6", 20.8, 25, "So caffeine doesn’t actually give you energy. It removes the signal telling you that you’re tired.")
            ]),
            Beat(id: "crash", title: "The crash", segments: [
                speech("crash-0", 25, 28, "When it wears off, all that built-up adenosine can flood your receptors at once,"),
                speech("crash-1", 28, 29.6, "which is why the crash can feel worse"),
                cut("crash-2", .filler, 29.6, 29.85, "like,"),
                speech("crash-3", 29.85, 32, "than if you hadn’t had coffee at all.")
            ]),
            Beat(id: "genetics", title: "Genetics", segments: [
                speech("genetics-0", 32, 37, "There’s also a genetics piece, where a gene called CYP1A2 controls how fast your liver breaks down caffeine."),
                speech("genetics-1", 37, 40.2, "Fast metabolizers clear it quickly, unlike slow metabolizers."),
                cut("genetics-2", .aside, 40.2, 42.9, "That’s why some people can have espresso at 10pm.")
            ]),
            Beat(id: "tolerance", title: "Tolerance", segments: [
                speech("tolerance-0", 42.9, 47, "And if you drink coffee every day, your brain adds adenosine receptors to compensate,"),
                speech("tolerance-1", 47, 49, "which means you need more caffeine to block them all."),
                speech("tolerance-2", 49, 52.8, "That’s what it means to build caffeine tolerance, and to enjoy a nice cup of coffee.")
            ])
        ]
        return Project(title: "Fixture", media: .bundled(SampleProject.mediaName), duration: 52.8, beats: beats, order: beats.map(\.id),
                       openerCandidate: Opener(start: 40.2, end: 42.9, text: "That’s why some people can have espresso at 10pm."))
    }
}
