import UIKit

/// 蓝牙设备选择器的数据模型（由 WebBluetoothBridge 生成并刷新）
struct BluetoothPickerModel {
    struct Row: Equatable {
        let id: String
        let name: String
        let detail: String
    }

    var scanning: Bool = true
    var rows: [Row] = []
    var showAll: Bool = false
    var namedCount: Int = 0
    var matchedCount: Int = 0
    var remember: Bool = true
}

/// Chrome 风格的蓝牙设备选择卡片（仿 Android Chrome「Select device」弹层）：
/// 浅灰背景 + 白色大圆角卡片，顶部蓝牙图标与「选择设备」标题，中间实时刷新设备列表
/// （名称 + 设备标识），底部为「允许此网站以后与所选设备建立后台连接」绿色开关。
final class BluetoothPickerViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {

    var onSelect: ((String) -> Void)?
    var onCancel: (() -> Void)?
    var onRescan: (() -> Void)?
    var onToggleAll: (() -> Void)?
    var onRememberChanged: ((Bool) -> Void)?

    private enum Metrics {
        static let cardRadius: CGFloat = 30
        static let cardMaxWidth: CGFloat = 384
        static let cardSideInset: CGFloat = 24
        static let rowHeight: CGFloat = 58
        static let listMaxHeight: CGFloat = 252
        static let listEmptyHeight: CGFloat = 148
        static let switchGreen = UIColor(red: 0.18, green: 0.80, blue: 0.35, alpha: 1)
    }

    private var model = BluetoothPickerModel()
    private var renderedRows: [BluetoothPickerModel.Row] = []
    private var hasAppeared = false
    private var isDismissing = false

    private let backdrop = UIView()
    private let card = UIView()
    private let closeButton = UIButton(type: .system)
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let statusLabel = UILabel()
    private let statusRow = UIStackView()
    private let statusContainer = UIView()
    private let listContainer = UIView()
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let stateStack = UIStackView()
    private let stateTitleLabel = UILabel()
    private let stateDetailLabel = UILabel()
    private let actionsContainer = UIView()
    private let actionsStack = UIStackView()
    private let showAllButton = UIButton(type: .system)
    private let rescanButton = UIButton(type: .system)
    private let rememberLabel = UILabel()
    private let rememberSwitch = UISwitch()
    private let footerStack = UIStackView()
    private let contentStack = UIStackView()
    private var listHeightConstraint: NSLayoutConstraint!

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        modalPresentationStyle = .overFullScreen
        buildHierarchy()
        apply(animated: false)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !hasAppeared {
            backdrop.alpha = 0
            card.alpha = 0
            card.transform = CGAffineTransform(scaleX: 0.92, y: 0.92).translatedBy(x: 0, y: 24)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasAppeared else { return }
        hasAppeared = true
        UIView.animate(
            withDuration: 0.3,
            delay: 0,
            usingSpringWithDamping: 0.86,
            initialSpringVelocity: 0.35,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.backdrop.alpha = 1
            self.card.alpha = 1
            self.card.transform = .identity
        }
    }

    // MARK: - 对外接口

    func update(_ newModel: BluetoothPickerModel) {
        let layoutChanged = newModel.rows != model.rows
            || newModel.scanning != model.scanning
            || newModel.showAll != model.showAll
            || newModel.namedCount != model.namedCount
            || newModel.matchedCount != model.matchedCount
        model = newModel
        loadViewIfNeeded()
        apply(animated: layoutChanged && view.window != nil)
    }

    func dismissFromBridge() {
        guard !isDismissing else { return }
        isDismissing = true
        guard isViewLoaded, view.window != nil, !isBeingDismissed else {
            if let presenter = presentingViewController {
                presenter.dismiss(animated: false)
            } else {
                dismiss(animated: false)
            }
            return
        }
        UIView.animate(
            withDuration: 0.18,
            delay: 0,
            options: [.curveEaseIn, .beginFromCurrentState]
        ) {
            self.backdrop.alpha = 0
            self.card.alpha = 0
            self.card.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
        } completion: { _ in
            self.dismiss(animated: false)
        }
    }

    // MARK: - 界面搭建

    private func buildHierarchy() {
        // 背景：浅灰遮罩（点击空白处取消）
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        backdrop.backgroundColor = UIColor(white: 0.925, alpha: 0.97)
        backdrop.isAccessibilityElement = true
        backdrop.accessibilityLabel = "关闭蓝牙设备选择器"
        backdrop.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleCancel)))
        view.addSubview(backdrop)

        // 白色大圆角卡片
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = UIColor(white: 0.985, alpha: 1)
        card.layer.cornerRadius = Metrics.cardRadius
        card.layer.cornerCurve = .continuous
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.16
        card.layer.shadowRadius = 30
        card.layer.shadowOffset = CGSize(width: 0, height: 14)
        view.addSubview(card)

        // 左上角关闭按钮
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.setImage(
            UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)),
            for: .normal
        )
        closeButton.tintColor = UIColor(white: 0.5, alpha: 1)
        closeButton.backgroundColor = UIColor(white: 0.92, alpha: 1)
        closeButton.layer.cornerRadius = 12
        closeButton.accessibilityLabel = "取消选择"
        closeButton.addAction(UIAction { [weak self] _ in self?.onCancel?() }, for: .touchUpInside)
        card.addSubview(closeButton)

        // 蓝牙图标
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = UIImage(
            systemName: "bluetooth",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 21, weight: .bold)
        )
        iconView.tintColor = UIColor(white: 0.06, alpha: 1)
        iconView.contentMode = .center

        // 标题
        titleLabel.text = "选择设备"
        titleLabel.font = .systemFont(ofSize: 17, weight: .bold)
        titleLabel.textColor = UIColor(white: 0.07, alpha: 1)
        titleLabel.textAlignment = .center

        // 扫描状态行
        spinner.color = UIColor(white: 0.55, alpha: 1)
        spinner.hidesWhenStopped = true
        spinner.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        spinner.setContentHuggingPriority(.required, for: .horizontal)
        statusLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        statusLabel.textColor = UIColor(white: 0.45, alpha: 1)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 2
        statusRow.translatesAutoresizingMaskIntoConstraints = false
        statusRow.axis = .horizontal
        statusRow.alignment = .center
        statusRow.spacing = 5
        statusRow.addArrangedSubview(spinner)
        statusRow.addArrangedSubview(statusLabel)
        statusContainer.translatesAutoresizingMaskIntoConstraints = false
        statusContainer.addSubview(statusRow)

        // 列表容器
        listContainer.translatesAutoresizingMaskIntoConstraints = false
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .clear
        tableView.separatorColor = UIColor(white: 0, alpha: 0.08)
        tableView.separatorInset = UIEdgeInsets(top: 0, left: 20, bottom: 0, right: 20)
        tableView.rowHeight = Metrics.rowHeight
        tableView.estimatedRowHeight = Metrics.rowHeight
        tableView.showsVerticalScrollIndicator = false
        tableView.alwaysBounceVertical = true
        tableView.contentInsetAdjustmentBehavior = .never
        tableView.tableFooterView = UIView()
        tableView.register(BluetoothDeviceCell.self, forCellReuseIdentifier: BluetoothDeviceCell.reuseID)
        tableView.dataSource = self
        tableView.delegate = self
        listContainer.addSubview(tableView)

        // 空状态 / 扫描中提示
        stateTitleLabel.font = .systemFont(ofSize: 14.5, weight: .semibold)
        stateTitleLabel.textColor = UIColor(white: 0.12, alpha: 1)
        stateTitleLabel.textAlignment = .center
        stateTitleLabel.numberOfLines = 0
        stateDetailLabel.font = .systemFont(ofSize: 12, weight: .regular)
        stateDetailLabel.textColor = UIColor(white: 0.48, alpha: 1)
        stateDetailLabel.textAlignment = .center
        stateDetailLabel.numberOfLines = 0
        stateStack.translatesAutoresizingMaskIntoConstraints = false
        stateStack.axis = .vertical
        stateStack.alignment = .fill
        stateStack.spacing = 6
        stateStack.addArrangedSubview(stateTitleLabel)
        stateStack.addArrangedSubview(stateDetailLabel)
        listContainer.addSubview(stateStack)

        // 操作按钮
        configurePill(showAllButton)
        configurePill(rescanButton)
        showAllButton.addAction(UIAction { [weak self] _ in self?.onToggleAll?() }, for: .touchUpInside)
        rescanButton.setTitle("重新扫描", for: .normal)
        rescanButton.addAction(UIAction { [weak self] _ in self?.onRescan?() }, for: .touchUpInside)
        actionsStack.translatesAutoresizingMaskIntoConstraints = false
        actionsStack.axis = .horizontal
        actionsStack.alignment = .center
        actionsStack.spacing = 8
        actionsStack.addArrangedSubview(showAllButton)
        actionsStack.addArrangedSubview(rescanButton)
        actionsContainer.translatesAutoresizingMaskIntoConstraints = false
        actionsContainer.addSubview(actionsStack)

        // 底部「允许后台连接」开关
        rememberLabel.text = "允许此网站以后与所选设备建立后台连接"
        rememberLabel.font = .systemFont(ofSize: 13.5, weight: .regular)
        rememberLabel.textColor = UIColor(white: 0.1, alpha: 1)
        rememberLabel.numberOfLines = 0
        rememberLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        rememberSwitch.onTintColor = Metrics.switchGreen
        rememberSwitch.isOn = true
        rememberSwitch.setContentHuggingPriority(.required, for: .horizontal)
        rememberSwitch.setContentCompressionResistancePriority(.required, for: .horizontal)
        rememberSwitch.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.model.remember = self.rememberSwitch.isOn
            self.onRememberChanged?(self.rememberSwitch.isOn)
        }, for: .valueChanged)
        footerStack.translatesAutoresizingMaskIntoConstraints = false
        footerStack.axis = .horizontal
        footerStack.alignment = .center
        footerStack.spacing = 14
        footerStack.isLayoutMarginsRelativeArrangement = true
        footerStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 4, leading: 20, bottom: 22, trailing: 20)
        footerStack.addArrangedSubview(rememberLabel)
        footerStack.addArrangedSubview(rememberSwitch)

        // 顶部留白 + 纵向内容栈
        let topSpacer = UIView()
        topSpacer.translatesAutoresizingMaskIntoConstraints = false
        topSpacer.heightAnchor.constraint(equalToConstant: 20).isActive = true
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .vertical
        contentStack.alignment = .fill
        contentStack.spacing = 0
        contentStack.addArrangedSubview(topSpacer)
        contentStack.addArrangedSubview(iconView)
        contentStack.addArrangedSubview(titleLabel)
        contentStack.addArrangedSubview(statusContainer)
        contentStack.addArrangedSubview(listContainer)
        contentStack.addArrangedSubview(actionsContainer)
        contentStack.addArrangedSubview(footerStack)
        contentStack.setCustomSpacing(4, after: topSpacer)
        contentStack.setCustomSpacing(7, after: iconView)
        contentStack.setCustomSpacing(1, after: titleLabel)
        contentStack.setCustomSpacing(8, after: statusContainer)
        contentStack.setCustomSpacing(4, after: listContainer)
        contentStack.setCustomSpacing(8, after: actionsContainer)
        card.addSubview(contentStack)
        // 关闭按钮盖在内容栈之上，避免左上角被内容栈拦截点击
        card.bringSubviewToFront(closeButton)

        listHeightConstraint = listContainer.heightAnchor.constraint(equalToConstant: Metrics.listEmptyHeight)

        let cardWidth = card.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -Metrics.cardSideInset * 2)
        cardWidth.priority = UILayoutPriority(999)
        let cardCenterY = card.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -18)
        cardCenterY.priority = UILayoutPriority(750)

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            cardWidth,
            card.widthAnchor.constraint(lessThanOrEqualToConstant: Metrics.cardMaxWidth),
            card.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -Metrics.cardSideInset * 2),
            cardCenterY,
            card.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            card.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),

            closeButton.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            closeButton.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            closeButton.widthAnchor.constraint(equalToConstant: 24),
            closeButton.heightAnchor.constraint(equalToConstant: 24),

            contentStack.topAnchor.constraint(equalTo: card.topAnchor),
            contentStack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            contentStack.bottomAnchor.constraint(equalTo: card.bottomAnchor),

            iconView.heightAnchor.constraint(equalToConstant: 28),
            titleLabel.heightAnchor.constraint(equalToConstant: 24),
            statusContainer.heightAnchor.constraint(equalToConstant: 24),

            statusRow.centerXAnchor.constraint(equalTo: statusContainer.centerXAnchor),
            statusRow.centerYAnchor.constraint(equalTo: statusContainer.centerYAnchor),
            statusRow.leadingAnchor.constraint(greaterThanOrEqualTo: statusContainer.leadingAnchor, constant: 12),
            statusRow.trailingAnchor.constraint(lessThanOrEqualTo: statusContainer.trailingAnchor, constant: -12),

            listHeightConstraint,
            tableView.topAnchor.constraint(equalTo: listContainer.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: listContainer.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: listContainer.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: listContainer.bottomAnchor),
            stateStack.centerYAnchor.constraint(equalTo: listContainer.centerYAnchor),
            stateStack.leadingAnchor.constraint(equalTo: listContainer.leadingAnchor, constant: 26),
            stateStack.trailingAnchor.constraint(equalTo: listContainer.trailingAnchor, constant: -26),

            actionsContainer.heightAnchor.constraint(equalToConstant: 34),
            actionsStack.centerXAnchor.constraint(equalTo: actionsContainer.centerXAnchor),
            actionsStack.centerYAnchor.constraint(equalTo: actionsContainer.centerYAnchor),
            actionsStack.leadingAnchor.constraint(greaterThanOrEqualTo: actionsContainer.leadingAnchor, constant: 12),
            actionsStack.trailingAnchor.constraint(lessThanOrEqualTo: actionsContainer.trailingAnchor, constant: -12),
        ])
    }

    private func configurePill(_ button: UIButton) {
        var config = UIButton.Configuration.filled()
        config.baseBackgroundColor = UIColor(white: 0.93, alpha: 1)
        config.baseForegroundColor = UIColor(white: 0.12, alpha: 1)
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 15, bottom: 7, trailing: 15)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = .systemFont(ofSize: 13, weight: .medium)
            return outgoing
        }
        button.configuration = config
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(equalToConstant: 34).isActive = true
    }

    // MARK: - 状态刷新

    private func apply(animated: Bool) {
        if model.scanning {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
        statusLabel.text = statusText()

        let isEmpty = model.rows.isEmpty
        tableView.isHidden = isEmpty
        stateStack.isHidden = !isEmpty
        stateTitleLabel.text = stateTitle()
        stateDetailLabel.text = stateDetail()

        if renderedRows != model.rows {
            renderedRows = model.rows
            tableView.reloadData()
        }

        let newHeight: CGFloat
        if isEmpty {
            newHeight = Metrics.listEmptyHeight
        } else {
            newHeight = min(CGFloat(model.rows.count) * Metrics.rowHeight + 1, Metrics.listMaxHeight)
        }
        let heightChanged = abs(listHeightConstraint.constant - newHeight) > 0.5
        listHeightConstraint.constant = newHeight

        let canToggleAll = !model.scanning && model.namedCount > 0 && model.namedCount > model.matchedCount
        showAllButton.isHidden = !canToggleAll
        showAllButton.setTitle(
            model.showAll ? "只看匹配设备" : "显示全部设备（\(model.namedCount) 个）",
            for: .normal
        )
        rescanButton.isHidden = model.scanning
        actionsContainer.isHidden = showAllButton.isHidden && rescanButton.isHidden

        if rememberSwitch.isOn != model.remember {
            rememberSwitch.setOn(model.remember, animated: false)
        }

        if animated && heightChanged {
            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                options: [.curveEaseOut, .beginFromCurrentState]
            ) {
                self.view.layoutIfNeeded()
            }
        } else {
            view.setNeedsLayout()
        }
    }

    private func statusText() -> String {
        if model.scanning {
            return model.rows.isEmpty ? "请保持车辆仪表通电，并让手机靠近车辆" : "正在扫描… 已发现 \(model.rows.count) 个设备"
        }
        if model.rows.isEmpty { return "扫描完成" }
        return "按信号强弱排序，点选要连接的设备"
    }

    private func stateTitle() -> String {
        if model.scanning { return "正在扫描蓝牙设备…" }
        if model.namedCount == 0 { return "未发现蓝牙设备" }
        return "未发现匹配的九号设备"
    }

    private func stateDetail() -> String {
        if model.scanning {
            return "正在搜索附近广播的蓝牙设备，通常需要几秒钟。"
        }
        if model.namedCount == 0 {
            return "请确认手机蓝牙已开启、车辆仪表已通电并靠近手机，然后点「重新扫描」。"
        }
        return "附近有 \(model.namedCount) 个其他蓝牙设备，可以点「显示全部设备」手动选择，或重新扫描。"
    }

    @objc private func handleCancel() {
        onCancel?()
    }

    // MARK: - UITableViewDataSource / Delegate

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        model.rows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: BluetoothDeviceCell.reuseID, for: indexPath)
        if let deviceCell = cell as? BluetoothDeviceCell, indexPath.row < model.rows.count {
            let row = model.rows[indexPath.row]
            deviceCell.configure(name: row.name, detail: row.detail)
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.row < model.rows.count else { return }
        onSelect?(model.rows[indexPath.row].id)
    }
}

/// 设备行：第一行加粗设备名，第二行灰色设备标识（与 Chrome 选择器一致）
final class BluetoothDeviceCell: UITableViewCell {
    static let reuseID = "BluetoothDeviceCell"

    private let nameLabel = UILabel()
    private let detailLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .default
        let selected = UIView()
        selected.backgroundColor = UIColor(white: 0.94, alpha: 1)
        selectedBackgroundView = selected
        isAccessibilityElement = true
        accessibilityTraits = .button

        nameLabel.font = .systemFont(ofSize: 15.5, weight: .semibold)
        nameLabel.textColor = UIColor(white: 0.08, alpha: 1)
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail

        detailLabel.font = .systemFont(ofSize: 12, weight: .regular)
        detailLabel.textColor = UIColor(white: 0.45, alpha: 1)
        detailLabel.numberOfLines = 1
        detailLabel.lineBreakMode = .byTruncatingTail

        [nameLabel, detailLabel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview($0)
        }
        NSLayoutConstraint.activate([
            nameLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            nameLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            nameLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 9),
            detailLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            detailLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),
            detailLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 3),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(name: String, detail: String) {
        nameLabel.text = name
        detailLabel.text = detail
        accessibilityLabel = "\(name)，\(detail)"
    }
}
