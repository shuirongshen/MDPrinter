# MDPrinter · MD转PDF

把 Markdown（`.md` / `.markdown`）批量转成适合打印的 A4 PDF，并支持一键静默打印。**完全离线、无需安装 Python / Node，体积仅约 2 MB。**

## 特点

- **开箱即用**：双击 **`MD转PDF.exe`** 即可打开图形界面（无黑框、无 VBScript 依赖），依托 Windows 自带的 Edge / Chrome 无头打印，无需额外环境。
- **完全离线 & 公式矢量清晰**：内置 `markdown-it 14.1.0` 与 `MathJax (tex-svg.js)`，断网也能把 LaTeX 公式渲染为矢量 SVG，放大打印不发糊。
- **批量拖拽 & 智能防覆盖**：支持同时拖入多个 `.md` 文件或文件夹（自动递归读取）；多文件夹时自动加目录前缀防止重名，同名文件自动追加 `(2)`、`(3)`。
- **适合打印的 A4 排版**：默认左边留 20mm 装订边，正文宋体 10.5pt、标题黑体、行距 1.75，表格与代码块尽量避免跨页断裂，字体嵌入 PDF。
- **一键打印**：支持选择打印机、份数（1~99）、双面长边翻转与“转完自动打印”。若系统安装了 SumatraPDF 会自动走静默命令行打印，未安装时自动回退至系统默认 PDF 打印。
- **支持命令行自动化**：

```powershell
powershell -ExecutionPolicy Bypass -File gui.ps1 -NoGui -Paths "某个文件夹" -OutDir "输出目录"
powershell -ExecutionPolicy Bypass -File gui.ps1 -NoGui -Paths "某个文件夹" -PrintAfter -Copies 2 -Duplex
```

## 快速使用

1. 下载并完整解压发布包到任意文件夹。
2. 双击 **`MD转PDF.exe`**（首次若弹出 Windows 安全提示，点「更多信息 → 仍要运行」）。
3. 把 `.md` 文件或文件夹拖进窗口，确认输出目录后点击「开始转换」，完成后即可点「一键打印」（或按 `Ctrl+P`）。

## 自定义排版样式

直接编辑 `assets\style.css` 即可调整字号、行距、字体与 `@page` 页边距。

## 系统要求

- Windows 10 / 11
- 已安装 Microsoft Edge 或 Google Chrome（Windows 10/11 默认自带 Edge）

## 开源许可

- 本项目脚本与启动器采用 **MIT License**（见 [`LICENSE`](./LICENSE)）。
- 内置的离线前端库 `markdown-it`（MIT）与 `MathJax`（Apache-2.0）详见 [`THIRD_PARTY_NOTICES.md`](./THIRD_PARTY_NOTICES.md)。
