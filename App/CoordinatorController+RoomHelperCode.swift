//
//  CoordinatorController+RoomHelperCode.swift
//  Greenroom Rooms
//
//  The Mac's way to `RoomHelperCodeLink`, which runs beside Control from the web and on the same beat
//  (`RoomWebBeside`); its service call is in `RoomWebServiceClients.swift`.
//

import Foundation

extension CoordinatorController {
    var roomHelperCode: RoomHelperCodeLink? { webBeside?.helpers }
}
