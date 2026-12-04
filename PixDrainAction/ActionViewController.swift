import UIKit
import Photos

/// One image found on the page, as reported by PixDrainPreprocess.js.
struct PageImage {
    let url: URL
    var width: Int
    var height: Int
    let kind: String
    var isSelected: Bool = false

    /// Larger side in pixels; 0 means "size not known yet".
    var maxSide: Int { max(width, height) }

    var sizeText: String {
        if width > 0 && height > 0 {
            return "\(width)×\(height)"
        }
        return "サイズ不明"
    }
}

private func photoStatusName(_ status: PHAuthorizationStatus) -> String {
    switch status {
    case .notDetermined: return "未決定"
    case .restricted: return "制限あり"
    case .denied: return "拒否"
    case .authorized: return "許可"
    case .limited: return "制限付き許可"
    @unknown default: return "不明(\(status.rawValue))"
    }
}

/// The action extension's main screen: a grid of the images found on the
/// current Safari page, with multi-select and save-to-Photos.
final class ActionViewController: UIViewController {

    // MARK: - State

    private var pageTitle: String = ""
    private var pageURL: URL?
    private var images: [PageImage] = []
    private var filteredIndices: [Int] = []
    private var minSideThresholds = [0, 100, 300, 500]
    private var didLoad = false
    private var loadDebug: String = ""
    private var isSaving = false

    private var thumbnails: [URL: UIImage] = [:]
    private var inFlightThumbnails: Set<URL> = []

    // MARK: - UI

    private let titleLabel = UILabel()
    private let countLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private let filterControl = UISegmentedControl(items: ["すべて", "≥100px", "≥300px", "≥500px"])
    private let progressView = UIProgressView(progressViewStyle: .bar)
    private let collectionView: UICollectionView
    private let selectAllButton = UIButton(type: .system)
    private let clearButton = UIButton(type: .system)
    private let saveButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .large)
    private let emptyLabel = UILabel()

    // MARK: - Init

    init() {
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 2
        layout.minimumLineSpacing = 2
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        buildLayout()
        loadPreprocessingResults()
    }

    private func buildLayout() {
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.text = "読み込み中…"

        countLabel.font = .preferredFont(forTextStyle: .caption1)
        countLabel.textColor = .secondaryLabel

        closeButton.setTitle("閉じる", for: .normal)
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)

        filterControl.selectedSegmentIndex = 0
        filterControl.addTarget(self, action: #selector(filterChanged), for: .valueChanged)

        progressView.isHidden = true

        collectionView.backgroundColor = .systemBackground
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(ImageCell.self, forCellWithReuseIdentifier: ImageCell.reuseID)
        collectionView.allowsMultipleSelection = true

        selectAllButton.setTitle("すべて選択", for: .normal)
        selectAllButton.addTarget(self, action: #selector(selectAllTapped), for: .touchUpInside)
        clearButton.setTitle("選択解除", for: .normal)
        clearButton.addTarget(self, action: #selector(clearTapped), for: .touchUpInside)
        saveButton.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        saveButton.addTarget(self, action: #selector(saveTapped), for: .touchUpInside)

        emptyLabel.text = "このページから画像が見つかりませんでした"
        emptyLabel.font = .preferredFont(forTextStyle: .subheadline)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.isHidden = true

        let headerText = UIStackView(arrangedSubviews: [titleLabel, countLabel])
        headerText.axis = .vertical
        headerText.spacing = 2

        let headerRow = UIStackView(arrangedSubviews: [headerText, closeButton])
        headerRow.axis = .horizontal
        headerRow.alignment = .top
        headerRow.spacing = 12

        let bottomRow = UIStackView(arrangedSubviews: [selectAllButton, clearButton, UIView(), saveButton])
        bottomRow.axis = .horizontal
        bottomRow.alignment = .center
        bottomRow.spacing = 16

        let stack = UIStackView(arrangedSubviews: [headerRow, filterControl, progressView, collectionView, bottomRow])
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)
        spinner.startAnimating()

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)

        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: guide.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -8),
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -24),
        ])
        refreshControls()
    }

    // MARK: - Loading the preprocessing result

    private func loadPreprocessingResults() {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        let receivedTypes = providers.flatMap { $0.registeredTypeIdentifiers }
        // The JS preprocessing result is registered as com.apple.property-list
        // (the value of kUTTypePropertyList) on current iOS versions; the
        // public.property-list spelling is kept as a fallback.
        let candidateTypes = ["com.apple.property-list", "public.property-list"]
        var match: (provider: NSItemProvider, type: String)?
        for type in candidateTypes {
            if let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(type) }) {
                match = (provider, type)
                break
            }
        }
        guard let match else {
            loadDebug = "plist添付なし（受信タイプ: \(receivedTypes.joined(separator: ", "))）"
            didFinishLoading()
            return
        }
        match.provider.loadItem(forTypeIdentifier: match.type, options: nil) { [weak self] item, error in
            let results = Self.parsePreprocessingResults(from: item)
            DispatchQueue.main.async {
                self?.pageURL = URL(string: results.base)
                self?.pageTitle = results.title
                self?.images = results.images
                if let error {
                    self?.loadDebug = "plist読み込みエラー: \(error.localizedDescription)"
                } else {
                    self?.loadDebug = results.note
                }
                self?.didFinishLoading()
            }
        }
    }

    private static func parsePreprocessingResults(
        from item: NSSecureCoding?
    ) -> (base: String, title: String, images: [PageImage], note: String) {
        var dict: NSDictionary?
        if let direct = item as? NSDictionary {
            dict = direct
        } else if let data = item as? Data,
                  let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
            dict = object as? NSDictionary
        }
        guard let dict else {
            return ("", "", [], "plistを辞書として読めなかった")
        }
        // On current iOS the wrapper key literally ends in "Key"
        // (NSExtensionJavaScriptPreprocessingResultsKey); accept both
        // spellings, then fall back to the wrapper's only dictionary value.
        let results: NSDictionary?
        if let r = dict["NSExtensionJavaScriptPreprocessingResultsKey"] as? NSDictionary {
            results = r
        } else if let r = dict["NSExtensionJavaScriptPreprocessingResults"] as? NSDictionary {
            results = r
        } else {
            results = dict.allValues.compactMap { $0 as? NSDictionary }.first
        }
        guard let results else {
            let keys = dict.allKeys.map { "\($0)" }.joined(separator: ", ")
            return ("", "", [], "結果キーがない（キー: \(keys)）")
        }
        let base = results["base"] as? String ?? ""
        let title = results["title"] as? String ?? ""
        var parsed: [PageImage] = []
        var rawCount = -1
        if let rawImages = results["images"] as? [[String: Any]] {
            rawCount = rawImages.count
            parsed = rawImages.compactMap { entry in
                guard let urlString = entry["url"] as? String,
                      let url = URL(string: urlString) else { return nil }
                return PageImage(
                    url: url,
                    width: (entry["w"] as? NSNumber)?.intValue ?? 0,
                    height: (entry["h"] as? NSNumber)?.intValue ?? 0,
                    kind: entry["kind"] as? String ?? "img"
                )
            }
        }
        let note = parsed.isEmpty ? "結果あり・画像0件（JS生データ: \(rawCount)件）" : ""
        return (base, title, parsed, note)
    }

    private func didFinishLoading() {
        didLoad = true
        spinner.stopAnimating()
        titleLabel.text = pageTitle.isEmpty ? (pageURL?.host ?? "PixDrain") : pageTitle
        if images.isEmpty, !loadDebug.isEmpty {
            emptyLabel.text = "このページから画像が見つかりませんでした\n\n【診断】\(loadDebug)"
        }
        emptyLabel.isHidden = !images.isEmpty
        applyFilter()
        refreshControls()
    }

    // MARK: - Filtering / selection

    private func applyFilter() {
        let threshold = minSideThresholds[filterControl.selectedSegmentIndex]
        filteredIndices = images.indices.filter { index in
            let side = images[index].maxSide
            // Unknown size (e.g. CSS backgrounds) always passes; the real
            // size is filled in once the thumbnail has downloaded.
            return threshold == 0 || side == 0 || side >= threshold
        }
        collectionView.reloadData()
    }

    private var selectedCount: Int { images.filter { $0.isSelected }.count }

    private func refreshControls() {
        let busy = isSaving || !didLoad
        countLabel.text = "全 \(images.count) 枚 ・ 選択 \(selectedCount) 枚"
        saveButton.setTitle("保存（\(selectedCount)）", for: .normal)
        saveButton.isEnabled = !busy && selectedCount > 0
        selectAllButton.isEnabled = !busy && !filteredIndices.isEmpty
        clearButton.isEnabled = !busy && selectedCount > 0
        filterControl.isEnabled = !busy
        closeButton.isEnabled = !isSaving
    }

    @objc private func filterChanged() {
        applyFilter()
        refreshControls()
    }

    @objc private func selectAllTapped() {
        for index in filteredIndices {
            images[index].isSelected = true
        }
        collectionView.reloadData()
        refreshControls()
    }

    @objc private func clearTapped() {
        for index in images.indices {
            images[index].isSelected = false
        }
        collectionView.reloadData()
        refreshControls()
    }

    @objc private func closeTapped() {
        let error = NSError(
            domain: "io.github.a1eiwan.pixdrain",
            code: 0,
            userInfo: [NSLocalizedDescriptionKey: "ユーザーがキャンセルしました"]
        )
        extensionContext?.cancelRequest(withError: error)
    }

    // MARK: - Saving

    @objc private func saveTapped() {
        let selected = images.filter { $0.isSelected }
        guard !selected.isEmpty, !isSaving else { return }
        isSaving = true
        progressView.progress = 0
        progressView.isHidden = false
        refreshControls()

        Task {
            let before = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                isSaving = false
                progressView.isHidden = true
                refreshControls()
                showAlert(
                    title: "保存できません",
                    message: "写真への追加が許可されていません（許可状態: \(photoStatusName(before)) → \(photoStatusName(status))）。PixDrainアプリ本体を開いて「写真への追加を許可する」を押してください（拡張機能の中では許可ダイアログが出ない場合があります）。",
                    dismissExtensionOnOK: false
                )
                return
            }

            // Sequential download + save: an action extension's memory
            // budget is small, so images are processed one at a time.
            var savedCount = 0
            var failures: [(url: String, reason: String)] = []
            for image in selected {
                do {
                    let data = try await Self.downloadData(from: image.url, referer: pageURL)
                    try await Self.saveDataToPhotos(data)
                    savedCount += 1
                } catch {
                    failures.append((image.url.absoluteString, error.localizedDescription))
                }
                progressView.progress = Float(savedCount + failures.count) / Float(selected.count)
            }

            isSaving = false
            progressView.isHidden = true
            refreshControls()

            var message = "\(selected.count)枚中 \(savedCount)枚を写真に保存しました。"
            if !failures.isEmpty {
                message += "\n\n失敗 \(failures.count)件:"
                for failure in failures.prefix(5) {
                    message += "\n• \(failure.url)\n　\(failure.reason)"
                }
                if failures.count > 5 {
                    message += "\n　…ほか \(failures.count - 5)件"
                }
            }
            showAlert(
                title: "保存結果",
                message: message,
                dismissExtensionOnOK: failures.isEmpty
            )
        }
    }

    private static func downloadData(from url: URL, referer: URL?) async throws -> Data {
        var request = URLRequest(url: url)
        if let referer {
            request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
        }
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse {
            if !(200..<300).contains(http.statusCode) {
                throw NSError(
                    domain: "PixDrain",
                    code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"]
                )
            }
            let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? ""
            if contentType.hasPrefix("text/html") {
                throw NSError(
                    domain: "PixDrain",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: "画像ではなくHTMLが返ってきました（アクセス制限の可能性）"]
                )
            }
        }
        return data
    }

    /// Saves the raw bytes as a photo asset so animated GIFs and modern
    /// formats (WebP/AVIF) keep their original encoding. If Photos rejects
    /// the raw data (some WebP files, for example), falls back to saving a
    /// PNG re-encode of the decoded image.
    private static func saveDataToPhotos(_ data: Data) async throws {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: data, options: nil)
            }
        } catch {
            guard let image = UIImage(data: data), let png = image.pngData() else {
                throw error
            }
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: png, options: nil)
            }
        }
    }

    private func showAlert(title: String, message: String, dismissExtensionOnOK: Bool) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
            if dismissExtensionOnOK {
                self?.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
            }
        })
        present(alert, animated: true)
    }

    // MARK: - Thumbnails

    private func loadThumbnail(for image: PageImage) {
        let url = image.url
        guard thumbnails[url] == nil, !inFlightThumbnails.contains(url) else { return }
        inFlightThumbnails.insert(url)
        var request = URLRequest(url: url)
        if let pageURL {
            request.setValue(pageURL.absoluteString, forHTTPHeaderField: "Referer")
        }
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            guard let self else { return }
            DispatchQueue.main.async {
                self.inFlightThumbnails.remove(url)
                guard let data, let uiImage = UIImage(data: data) else { return }
                self.thumbnails[url] = uiImage
                guard let modelIndex = self.images.firstIndex(where: { $0.url == url }) else { return }
                if self.images[modelIndex].width == 0 {
                    self.images[modelIndex].width = Int(uiImage.size.width * uiImage.scale)
                    self.images[modelIndex].height = Int(uiImage.size.height * uiImage.scale)
                }
                if let visibleIndex = self.filteredIndices.firstIndex(of: modelIndex) {
                    self.collectionView.reloadItems(at: [IndexPath(item: visibleIndex, section: 0)])
                }
            }
        }.resume()
    }
}

// MARK: - Collection view

extension ActionViewController: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        filteredIndices.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ImageCell.reuseID, for: indexPath) as! ImageCell
        let image = images[filteredIndices[indexPath.item]]
        cell.configure(
            thumbnail: thumbnails[image.url],
            sizeText: image.sizeText,
            selected: image.isSelected
        )
        if thumbnails[image.url] == nil {
            loadThumbnail(for: image)
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        guard !isSaving else { return }
        let modelIndex = filteredIndices[indexPath.item]
        images[modelIndex].isSelected.toggle()
        collectionView.reloadItems(at: [indexPath])
        refreshControls()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let columns: CGFloat = 3
        let spacing: CGFloat = 2 * (columns - 1)
        let side = floor((collectionView.bounds.width - spacing) / columns)
        return CGSize(width: side, height: side)
    }
}

// MARK: - Cell

final class ImageCell: UICollectionViewCell {
    static let reuseID = "ImageCell"

    private let imageView = UIImageView()
    private let sizeLabel = UILabel()
    private let badgeView = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .secondarySystemBackground

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(imageView)

        sizeLabel.font = .systemFont(ofSize: 10)
        sizeLabel.textColor = .white
        sizeLabel.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        sizeLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(sizeLabel)

        badgeView.tintColor = .systemBlue
        badgeView.backgroundColor = .white
        badgeView.layer.cornerRadius = 11
        badgeView.clipsToBounds = true
        badgeView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(badgeView)

        contentView.layer.borderColor = UIColor.systemBlue.cgColor

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            sizeLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            sizeLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -2),
            badgeView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            badgeView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
            badgeView.widthAnchor.constraint(equalToConstant: 22),
            badgeView.heightAnchor.constraint(equalToConstant: 22),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageView.image = nil
        sizeLabel.text = nil
    }

    func configure(thumbnail: UIImage?, sizeText: String, selected: Bool) {
        imageView.image = thumbnail
        sizeLabel.text = " \(sizeText) "
        badgeView.isHidden = !selected
        contentView.layer.borderWidth = selected ? 3 : 0
    }
}
