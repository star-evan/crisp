cask "crisp" do
  version "0.1.0"
  sha256 :no_check # Replace with dist/Crisp-macos-universal.zip.sha256 on tagged release

  url "https://github.com/star-evan/crisp/releases/download/v#{version}/Crisp-macos-universal.zip"
  name "Crisp"
  desc "Sub-millisecond clipboard manager powered by Rust and native AppKit with offline OCR"
  homepage "https://github.com/star-evan/crisp"

  depends_on macos: ">= :sonoma"

  app "Crisp.app"

  zap trash: [
    "~/Library/Application Support/Crisp",
    "~/Library/Preferences/dev.star-evan.crisp.plist",
  ]
end
