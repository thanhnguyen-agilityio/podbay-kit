# pb-status answer format

Change the layout here; the steps are in `SKILL.md`. Language: Vietnamese. Short bullets, one idea per line. The sections stay in this order, most important first. Section 1 always comes first, also when it is empty. An empty section gets one line: `Không có`.

First line: `Status lúc HH:MM · <machine> 🟢 · <machine> 🟢` (🔴 for a machine that is online but broken, ⚪ for offline). An offline machine also gets a line right under it: `⚪ <machine>: offline, bỏ qua`.

1. 🔴 Cần chị làm ngay
   Questions waiting for the user, sessions waiting for input, decisions, open blockers, hotfixes. Per line: what, which machine and session, waiting since when, what the user must do. Empty: `Không có gì cần chị.`
2. ⚠️ Vấn đề và thay đổi so với lần report trước
   Only what changed since the last status file: new, finished, new errors, risks, delays.
3. 📋 Status của em (supervisor)
   What was handed to which orchestrator on which machine; what is left or not handed out; what waits for an orchestrator's answer, and for how long.
4. ⚙️ Orchestrator trên từng máy
   Per machine: each running job, its state (running, blocked, waiting, done), progress, errors.
5. 📊 Năng lực xử lý
   Sessions running per machine and in total. How much more each machine can take: sessions, load, free disk, rate limits when known. End with one concrete proposal, for example "<machine> nhận thêm được 2 việc nhỏ; <machine> đang đầy". Rules from the roles: max 3 big streams; build slots follow free disk.
6. ✅ Việc hôm nay
   Today's tasks from `tasks.md` with their state. X% done, Y% left, by count; say so when task sizes differ a lot. Say whether today's report file exists and whether this status updated it.
7. 📝 Cập nhật report
   File exists: `Đã cập nhật <path>`. The address "chị" and "em" is the team's choice; change it here. File missing: `Hôm nay chưa có file report, chị muốn em tạo không?`

Anything not confirmed: `❓ chưa xác nhận được` plus the reason.
