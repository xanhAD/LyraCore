# LyraCore

[**Tải bản 0.1.2 cho Windows x64**](https://github.com/xanhAD/LyraCore/releases/download/v0.1.2/LyraCore-0.1.2-windows-x64.zip) · [English](README.md)

LyraCore giúp AI đọc ít mã hơn. Xem mức tiết kiệm ước tính trong **Tổng quan** và dùng **Lọc log** để rút gọn kết quả terminal trước khi gửi cho AI.

## Cài đặt

1. Giải nén và giữ `LyraCore Desktop.exe` cùng thư mục với `lyracore.exe`.
2. Mở **LyraCore Desktop**. Ứng dụng mặc định dùng tiếng Anh. Bấm **Tiếng Việt** ở thanh bên rồi chọn **Chọn dự án → Kết nối**.
3. Chọn Cursor, VS Code, Claude Desktop, Claude Code hoặc Codex (cần [Codex CLI](https://github.com/openai/codex)). Bấm **Tích hợp** rồi mở lại ứng dụng AI.

Với ứng dụng MCP qua stdio khác, chọn **MCP khác → Sao chép JSON** rồi dán vào cấu hình của ứng dụng. Sau khi cài, bạn có thể đóng LyraCore Desktop.

Bật **Cài đặt → Ghi nhớ cấu trúc dự án** để dùng lại chỉ mục hàm và nơi gọi giữa các phiên. Chạy kiểm thử qua `lyracore run` để lọc kết quả terminal trước khi gửi cho AI.

LyraCore chạy trên máy bạn, không gửi mã hay thống kê về nhà phát triển. Ứng dụng AI có thể gửi kết quả công cụ đến nhà cung cấp của họ.
