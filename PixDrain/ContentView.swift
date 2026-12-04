import Photos
import SwiftUI

/// The host app does not do the image collecting itself — that lives in the
/// PixDrainAction action extension. This screen explains how to turn the
/// extension on in Safari's share sheet, and hosts the Photos add-only
/// authorization request: the prompt is not reliably presented from inside
/// an action extension, so the grant is obtained here, in the app itself
/// (the extension shares the app's Photos permission).
struct ContentView: View {
    @State private var photoStatus: PHAuthorizationStatus =
        PHPhotoLibrary.authorizationStatus(for: .addOnly)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                permission
                steps
                notes
            }
            .padding(20)
        }
        .onAppear {
            photoStatus = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        }
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("写真への保存許可")
                .font(.headline)
            Text("現在の状態: \(statusText)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if photoStatus != .authorized && photoStatus != .limited {
                Button("写真への追加を許可する") {
                    Task {
                        photoStatus = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                    }
                }
                .buttonStyle(.borderedProminent)
                Text("拡張機能の中では許可ダイアログが出ないことがあるため、許可はこのアプリ本体で行います。許可すると拡張機能からも保存できるようになります。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var statusText: String {
        switch photoStatus {
        case .notDetermined: return "未決定（まだ許可していません）"
        case .restricted: return "制限あり"
        case .denied: return "拒否（設定 > プライバシーとセキュリティ > 写真 で変更できます）"
        case .authorized: return "許可済み"
        case .limited: return "制限付きで許可済み"
        @unknown default: return "不明"
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "square.and.arrow.down.on.square")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text("PixDrain")
                .font(.largeTitle.bold())
            Text("Safariで開いているページの画像を一覧表示し、選んだものを写真ライブラリにまとめて保存する拡張機能です。")
                .foregroundStyle(.secondary)
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("使い方")
                .font(.headline)
            stepRow(number: 1, text: "Safariで、保存したい画像のあるページを開きます。")
            stepRow(number: 2, text: "共有ボタン（□に↑のアイコン）をタップします。")
            stepRow(number: 3, text: "共有シートの一番下にある「アクションを編集...」を開き、PixDrainをオンにします（初回のみ）。")
            stepRow(number: 4, text: "共有シートからPixDrainを選ぶと、そのページの画像が一覧で表示されます。")
            stepRow(number: 5, text: "保存したい画像を選んで「保存」を押すと、写真ライブラリに保存されます。")
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("メモ")
                .font(.headline)
            Text("・ 保存には上の「写真への保存許可」が必要です。許可はこのアプリ本体で行います。")
            Text("・ 遅延読み込みのページでは、先に一番下までスクロールして画像を表示させてから呼び出すと拾い漏れが減ります。")
            Text("・ ページが参照していない画像（canvas描画など）や、ログインが必要な画像は取得できない場合があります。")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    private func stepRow(number: Int, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.subheadline.bold())
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.accentColor.opacity(0.15)))
            Text(text)
                .font(.subheadline)
        }
    }
}

#Preview {
    ContentView()
}
