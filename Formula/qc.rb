# Homebrew formula for qc.
#   brew tap protto2010/qc https://github.com/Protto2010/QC
#   brew install qc            (or: brew install --HEAD qc for the newest code)
class Qc < Formula
  desc "Quick commands: pick a project, pick a numbered command, it runs"
  homepage "https://protto2010.github.io/QC/"
  url "https://github.com/Protto2010/QC.git", branch: "main"
  version "1.4.0"
  head "https://github.com/Protto2010/QC.git", branch: "main"

  def install
    bin.install "qc"
    pkgshare.install "AI_GUIDE.md", "mcp", "examples"
    generate_completions_from_executable(bin/"qc", "completion", shells: [:bash, :zsh, :fish])
  end

  def caveats
    <<~EOS
      Projects live in ~/.config/qc/projects. Start with:
        qc new myserver "My server" ~/servers/my
        qc templates
    EOS
  end

  test do
    ENV["QC_HOME"] = testpath/"qc"
    system bin/"qc", "new", "t", "Test"
    system bin/"qc", "add", "t", "Hello", "echo hi"
    assert_equal "hi", shell_output("#{bin}/qc t 1").strip
  end
end
