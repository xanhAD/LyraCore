# LyraCore

[English](README.md)

LyraCore giúp Codex tiết kiệm token bằng cách đọc phần mã cần thiết và bỏ qua nội dung không đổi khi đọc lại.

## Cài một lần cho mỗi dự án

1. [Tải LyraCore cho Windows x64](https://github.com/xanhAD/LyraCore/releases/download/v0.1.0/LyraCore-0.1.0-windows-x64.zip) và giải nén vào một thư mục cố định.
2. Nếu chưa có lệnh `codex`, hãy cài [Codex CLI](https://github.com/openai/codex).
3. Mở PowerShell trong thư mục chứa `lyracore.exe`. Thay `D:\DuAn\WebShop` bằng thư mục dự án của bạn rồi chạy lệnh sau.

```powershell
.\lyracore.exe setup "D:\DuAn\WebShop"
```

Trong Codex, **mở chat mới ở dự án đó** rồi hỏi như bình thường, chẳng hạn “Phần đăng nhập nằm ở đâu?” Codex có thể tự dùng LyraCore khi cần.
