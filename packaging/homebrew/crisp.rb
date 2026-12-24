cask "crisp" do
  version "0.2.0"
  sha256 "c7a88004d7001391b520becab473e7f8358c3553bbc9d9a59e67e5d62b70de20"

  url "https://github.com/star-evan/crisp/releases/download/v#{version}/Crisp-macos-universal.zip"
  name "Crisp"
  desc "Sub-millisecond clipboard manager powered by Rust and native macOS 26/27 Liquid Glass with offline OCR & AI Skill/MCP"
  homepage "https://github.com/star-evan/crisp"

  depends_on macos: ">= :tahoe"

  app "Crisp.app"

  postflight do
    system_command "/usr/bin/xattr", args: ["-cr", "#{appdir}/Crisp.app"]
  end

  zap trash: [
    "~/Library/Application Support/Crisp",
    "~/Library/Preferences/dev.star-evan.crisp.plist",
  ]
end
