//
//  ExportRunner.swift
//  Greenroom
//
//  One export, from the press of Export to the file on disk. The request is taken once, at the press, and is all a queued,
//  retried or restarted export uses; this is the one owner that runs it (the file itself is made safely by `SafeOutput`).
//
//  Spec: editor-redesign "Export safety" EX1, EX2
//
import AVFoundation
import Foundation

/// What the person asked for when they pressed Export. Nothing here is read again from the editor.
struct ExportRequest {
    enum Content {
        /// The working draft as it was.
        case draft(ExportRecipe)
        /// A saved version's edit, drawn from the original take when the job runs.
        case version(TakeEditDocument)
    }

    let content: Content
    let take: URL
    let output: URL
    let format: ExportFormat
    let quality: ExportQuality
    let lengthSeconds: Double?
    /// The saved version this video is the picture of (time-maps.md TM9); nil for a draft with changes.
    let versionId: String?
    let sendToSession: Bool
    let title: String
    /// Every file the edit reads; `output` must be none of them (EX3).
    let inputs: [URL]

    init(content: Content, take: URL, output: URL, format: ExportFormat, quality: ExportQuality, lengthSeconds: Double?,
         versionId: String?, sendToSession: Bool, title: String, edit: TakeEditDocument) {
        self.content = content
        self.take = take
        self.output = output
        self.format = format
        self.quality = quality
        self.lengthSeconds = lengthSeconds
        self.versionId = versionId
        self.sendToSession = sendToSession
        self.title = title
        var inputs = ExportRules.inputs(take: take, edit: edit)
        if case .draft(let recipe) = content { inputs += recipe.inputURLs }
        self.inputs = inputs
    }
}

@MainActor
enum ExportRunner {
    /// Throws `CancellationError` when cancelled at any point before the file is in place, and leaves the destination as it was
    /// on every failure. `timeMap` gives the map written beside the video.
    static func run(_ request: ExportRequest, timeMap: (ExportRecipe, URL) async -> TimeMap?,
                    onProgress: @escaping (Double) -> Void) async throws {
        try Task.checkCancellation()
        let recipe: ExportRecipe
        switch request.content {
        case .draft(let captured): recipe = captured
        case .version(let edit): recipe = try await VersionRender.recipe(take: request.take, edit: edit)
        }
        let map = await timeMap(recipe, request.take)
        try Task.checkCancellation()
        try await VideoExporter.export(recipe: recipe, to: request.output, hevc: request.format.isHEVC,
                                       maxHeight: request.quality.maxHeight, fileType: request.format.fileType,
                                       protecting: request.inputs, timeMap: map, onProgress: onProgress)
    }
}
