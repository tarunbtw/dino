//
//  main.swift
//  dino
//

import AppKit
import SwiftUI

signal(SIGPIPE, SIG_IGN)
UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true])

let cliHandled = MainActor.assumeIsolated {
    DinoCLIManager.run()
}

if cliHandled {
    exit(0)
}

DinoApp.main()
