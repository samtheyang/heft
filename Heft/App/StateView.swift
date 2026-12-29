import UIKit

/// What the grid shows when it has no photos to show.
final class StateView: UIView {
    struct Message {
        var symbol: String
        var title: String
        var detail: String
        var action: (title: String, run: () -> Void)?
    }

    private let icon = UIImageView()
    private let title = UILabel()
    private let detail = UILabel()
    private let button = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .large)
    private var run: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        icon.tintColor = .secondaryLabel
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 44, weight: .light)
        title.font = .preferredFont(forTextStyle: .title2)
        detail.font = .preferredFont(forTextStyle: .body)
        detail.textColor = .secondaryLabel
        for label in [title, detail] {
            label.numberOfLines = 0
            label.textAlignment = .center
            label.adjustsFontForContentSizeCategory = true
        }
        var look = UIButton.Configuration.filled()
        look.cornerStyle = .capsule
        look.buttonSize = .large
        look.baseForegroundColor = .systemBackground
        button.configuration = look
        button.addTarget(self, action: #selector(tapped), for: .touchUpInside)
        spinner.hidesWhenStopped = true

        let stack = UIStackView(arrangedSubviews: [spinner, icon, title, detail, button])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 380),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -48),
        ])
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    func showLoading() {
        spinner.startAnimating()
        for view in [icon, title, detail, button] as [UIView] { view.isHidden = true }
    }

    func show(_ message: Message) {
        spinner.stopAnimating()
        icon.image = UIImage(systemName: message.symbol)
        title.text = message.title
        detail.text = message.detail
        button.configuration?.title = message.action?.title
        run = message.action?.run
        for view in [icon, title, detail] as [UIView] { view.isHidden = false }
        button.isHidden = message.action == nil
    }

    @objc private func tapped() { run?() }
}
