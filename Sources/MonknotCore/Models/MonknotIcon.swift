import Foundation

/// Every glyph Monknot draws, named for what it means (design.md §8). Views, menus and Preview's page
/// ask for a glyph by one of these names; `MonknotIconArtwork` draws it.
public enum MonknotIcon: String, CaseIterable, Sendable {
    // What a file holds (`WorkspaceFileGlyph`).
    case note
    case pdf
    case plainText
    case webPage
    case code
    case data
    case table
    case image
    case video
    case audio
    case page

    // Folders and the workspace.
    case folder
    case folderPlus
    case revealInFinder

    // The window.
    case sidebar
    case terminalPanel
    case pageStrip
    case back
    case forward
    case search
    case settings
    case terminal
    case expand
    case contract
    case outline
    case goToLine
    case source
    case preview

    // Marks.
    case close
    case plus
    case minus
    case check
    case more
    case chevronUp
    case chevronDown
    case chevronRight
    case arrowUp
    case arrowDown

    // What a command does.
    case compose
    case rename
    case copy
    case duplicate
    case cut
    case paste
    case trash
    case link
    case unlink
    case relativePath
    case openLink
    case save
    case share
    case exportPDF
    case undo
    case redo
    case reload
    case turnInto
    case collapseAll
    case pin
    case pinned
    case unpin
    case closeOthers
    case matchCase
    case wholeWord
    case replace

    // State.
    case info
    case tip
    case important
    case warning
    case warningFilled
    case caution
    case success
    case ambiguous
    case leadsTo

    // Blocks and text.
    case textStyle
    case bulletedList
    case numberedList
    case checklist
    case toggleList
    case callout
    case quote
    case divider
    case pageLink
    case sound
    case attachment
    case bookmark
    case contents
    case calendar
    case emoji
    case bold
    case italic
    case underline
    case strikethrough
    case inlineCode
    case alignLeft
    case alignCenter
    case alignRight
    case rowAbove
    case rowBelow
    case columnLeft
    case columnRight

    // PDF and image tools.
    case select
    case highlighter
    case pen
    case eraser
    case textBox
    case textCursor
    case pages
    case comments
    case brightPage
    case dimPage
    case darkPage

    // Settings.
    case appearance
    case keyboard

    // What can be moved or opened.
    case grip
    case disclosure

    // Keys, on the caps beside writing assistance's suggestions.
    case tabKey
    case deleteKey
}
