import UIKit

extension UIViewController {
    /// Asks whether the items in the albums should go as well, and when they should, asks again with
    /// everything that reaches. iOS adds its own question after `delete`.
    func confirm(_ removal: AlbumRemoval, from source: UIPopoverPresentationControllerSourceItem,
                 delete: @escaping (_ includingItems: Bool) -> Void) {
        let sheet = UIAlertController(title: removal.question, message: removal.explanation, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: removal.albumsAction, style: .default) { _ in delete(false) })
        if !removal.members.isEmpty {
            sheet.addAction(UIAlertAction(title: removal.itemsAction, style: .destructive) { [weak self] _ in
                self?.confirmItems(of: removal, delete: { delete(true) })
            })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
        sheet.popoverPresentationController?.sourceItem = source
        present(sheet, animated: true, completion: nil)
    }

    /// Nothing that goes from a shared album can be brought back.
    func confirmShared(_ question: String, _ action: String, from source: UIPopoverPresentationControllerSourceItem,
                       delete: @escaping () -> Void) {
        let sheet = UIAlertController(title: question, message: SharedWarning.explanation, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: action, style: .destructive) { _ in delete() })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
        sheet.popoverPresentationController?.sourceItem = source
        present(sheet, animated: true, completion: nil)
    }

    private func confirmItems(of removal: AlbumRemoval, delete: @escaping () -> Void) {
        let alert = UIAlertController(title: removal.itemsQuestion, message: removal.itemsWarning, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
        let action = "Delete \(Labels.count(removal.members.count).capitalized)"
        alert.addAction(UIAlertAction(title: action, style: .destructive) { _ in delete() })
        present(alert, animated: true, completion: nil)
    }
}
