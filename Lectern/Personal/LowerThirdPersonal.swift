//
//  LowerThirdPersonal.swift
//  Lectern
//
//  What the name caption starts with: an empty name and role, for you to fill
//  in under Settings > Export, and a plain theme.
//
//  To start with your own name, role and theme instead, copy the two files in
//  PersonalExample/ as described there. The copies are ignored by Git, and
//  this file steps aside when they are present.
//

#if !LECTERN_PERSONAL_CAPTION

    import Foundation

    nonisolated extension LowerThirdTheme {
        /// Themes added by a local file. There are none in a plain build.
        static let personalThemes: [LowerThirdTheme] = []
    }

    nonisolated enum LowerThirdPersonal {
        static let name = ""
        static let role = ""
        static let themeID = LowerThirdTheme.slate.id
    }

#endif
