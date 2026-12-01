import Foundation

/// The bytes and items of the Cleanup leaves by subcategory, added up in one pass, so that a drawing asks for the
/// totals of any subcategories without going through the leaves again.
struct JunkSweepTotals {
    typealias SubCategory = JunkSweepScreen.SubCategory

    private var bytes: [SubCategory: Int64] = [:]
    private var selectedBytes: [SubCategory: Int64] = [:]
    private var selectedItems: [SubCategory: Int] = [:]

    init(_ leaves: [JunkSweepScreen.CleanupLeafItem]) {
        for leaf in leaves {
            bytes[leaf.subCategory, default: 0] += leaf.sizeBytes
            if leaf.isSelected {
                selectedBytes[leaf.subCategory, default: 0] += leaf.sizeBytes
                selectedItems[leaf.subCategory, default: 0] += leaf.itemCount
            }
        }
    }

    /// The bytes of the leaves in `scope`, each subcategory counted once however often it is listed.
    func total(for scope: [SubCategory]) -> Int64 {
        Set(scope).reduce(Int64(0)) { $0 + (bytes[$1] ?? 0) }
    }

    /// The bytes of the selected leaves in `scope`.
    func selected(for scope: [SubCategory]) -> Int64 {
        Set(scope).reduce(Int64(0)) { $0 + (selectedBytes[$1] ?? 0) }
    }

    /// The items of the selected leaves in `scope`.
    func selectedCount(for scope: [SubCategory]) -> Int {
        Set(scope).reduce(0) { $0 + (selectedItems[$1] ?? 0) }
    }
}
