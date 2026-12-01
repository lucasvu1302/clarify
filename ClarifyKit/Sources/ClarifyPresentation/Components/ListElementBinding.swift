import SwiftUI

/// An element of a list with its place in the list, for a `ForEach` that shows some of the list and binds each row to
/// its element.
struct Indexed<Element: Identifiable>: Identifiable {
    let index: Int
    let element: Element

    var id: Element.ID { element.id }
}

extension Binding {
    /// A binding to the element of this list with `item`'s id: through `index` while the list still has it there, by
    /// its id once the list has changed, and as `item` once it is gone, where writing changes nothing.
    func element<Item: Identifiable>(_ item: Item, at index: Int) -> Binding<Item> where Value == [Item] {
        Binding<Item>(
            get: {
                let list = wrappedValue
                if index < list.count, list[index].id == item.id {
                    return list[index]
                }
                return list.first { $0.id == item.id } ?? item
            },
            set: { newValue in
                var list = wrappedValue
                if index < list.count, list[index].id == item.id {
                    list[index] = newValue
                } else if let found = list.firstIndex(where: { $0.id == item.id }) {
                    list[found] = newValue
                } else {
                    return
                }
                wrappedValue = list
            })
    }
}
