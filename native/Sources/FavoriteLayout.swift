import Foundation
import CoreGraphics

// Keep the last row useful: never a lone tile when the one before is full
// (three per row: 4 → 2+2; four per row: 5 → 3+2).
func favoriteRowSizes(_ count: Int, perRow: Int = 3) -> [Int] {
    var remaining = max(0, min(12, count)), rows: [Int] = []
    while remaining > 0 {
        let size = remaining == perRow + 1 ? perRow - 1 : min(perRow, remaining)
        rows.append(size); remaining -= size
    }
    return rows
}
/// Like Arc, the row follows the sidebar's width as you resize it: as many tiles
/// as fit at 56 pt or wider each (inside 14 pt padding, 7 pt gaps), from 3 to 4.
func favoritesPerRow(sidebarWidth: CGFloat) -> Int { min(4, max(3, Int((sidebarWidth - 28 + 7) / (56 + 7)))) }
