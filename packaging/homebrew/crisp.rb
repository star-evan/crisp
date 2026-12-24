cask "crisp" do
  version "0.2.0"
  sha256 "99e6e9c467d7ac7bdcea3e0781a1f8436d40e64240fde83e2e10e9cb7d3346b4"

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
