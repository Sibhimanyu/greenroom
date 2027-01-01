//
//  LabAdminView.swift
//
//  A stand-in: Admin is built on its own branch and replaces this file.
//
import SwiftUI

struct LabAdminView: View {
    let lab: LabPlace
    let client: LabLabsClient

    var body: some View {
        Text(lab.name).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
