//
//  CaptionPlacement.swift
//  Lectern
//
//  Where burnt-in captions sit in the frame and how large their text is, as
//  chosen for an export. ExportOverlayLayout turns the choice into a zone, and
//  keeps the name caption clear of it.
//

import Foundation

/// The part of the frame the captions sit in.
nonisolated enum CaptionPlacement: String, CaseIterable, Identifiable, Equatable, Sendable {
    /// The bottom of the frame, where captions have always been.
    case lower
    case middle
    case upper

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .lower: return "Lower"
        case .middle: return "Middle"
        case .upper: return "Upper"
        }
    }

    var detail: String {
        switch self {
        case .lower: return "Along the bottom of the picture."
        case .middle: return "Across the middle of the picture."
        case .upper: return "Along the top of the picture."
        }
    }
}

/// How large the caption text is, as a share of the usual size.
nonisolated enum CaptionSize: String, CaseIterable, Identifiable, Equatable, Sendable {
    case small
    /// The size captions have always been.
    case medium
    case large

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }

    /// What the usual font size is multiplied by.
    var scale: Double {
        switch self {
        case .small: return 0.8
        case .medium: return 1
        case .large: return 1.25
        }
    }
}
