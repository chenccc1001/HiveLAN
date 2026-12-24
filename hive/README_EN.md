# Connect another computer and run your first task

<p>
  <a href="README.md"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/%E9%98%85%E8%AF%BB-%E4%B8%AD%E6%96%87-eda94a?labelColor=3a4158&style=flat-square" /><img alt="阅读中文版" src="https://img.shields.io/badge/%E9%98%85%E8%AF%BB-%E4%B8%AD%E6%96%87-eda94a?labelColor=1d2233&style=flat-square" /></picture></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="../docs/assets/start-steps-en-mobile-dark.svg?v=3" />
    <source media="(prefers-color-scheme: dark)" srcset="../docs/assets/start-steps-en-dark.svg?v=2" />
    <source media="(max-width: 600px)" srcset="../docs/assets/start-steps-en-mobile.svg?v=3" />
    <img src="../docs/assets/start-steps-en.svg?v=2" width="100%" alt="Send a message on your main computer, paste one line on the other one, then watch the first task start." />
  </picture>
</p>

This is the longer version of the three steps under [Start](../README_EN.md#start) on the front page. If those went smoothly, you don't need it. If you're stuck, go to the section for the step you're on and look for the message you see.

Codex on your main computer is the **queen**: it hands out tasks and checks the results. Codex on the other computer is a **worker**: it does the job and reports back. Both computers can be Macs, both can be Windows PCs, or you can use one of each. Only connect computers you control and trust. [What changes on the other computer](#what-changes-on-the-other-computer) explains why.

HiveLAN's windows and terminal messages use the display language of the computer they appear on. This guide quotes the English ones.

**On this page:** [Send a message on your main computer](#send-a-message-on-your-main-computer) · [Paste one line on the other computer](#paste-one-line-on-the-other-computer) · [Watch the first task start](#watch-the-first-task-start) · [What changes on the other computer](#what-changes-on-the-other-computer) · [Update, switch computers or uninstall](#update-switch-computers-or-uninstall)

<br>

## Send a message on your main computer

1. Get both computers online. If one is a laptop, plug it in and keep the lid open.
   - **Mac:** you need macOS 13.5 or later. To check, choose Apple menu → About This Mac.
   - **Windows:** Windows 11 is best. If you're still on Windows 10, install all its updates first. You need the 64-bit version of 22H2. To see which version you have, press <kbd>Windows</kbd> + <kbd>R</kbd>, type `winver` and press <kbd>Enter</kbd>. A PC on a version older than 1809 can't be a worker. Versions 1809 to 21H2 are not tested yet.

   On the other computer, sign in with the account you normally install apps with (an administrator), and make sure chatgpt.com opens in the browser. If it's a Mac, that account needs a login password, because you'll be asked for it. Never set one? Go to System Settings → Users & Groups, click the ⓘ next to the account, then use **Change…** to set one.

   If the other computer goes online through a proxy app, turn on the app's TUN mode (also called enhanced mode). With only the system proxy on, web pages open but the worker's Codex can't connect.
2. Install Tailscale on your main computer only ([Mac](https://tailscale.com/download/mac) · [Windows](https://tailscale.com/download/windows)). Sign in with an Apple, Microsoft or Google account and connect. You can't sign up with just an email address. If your Mac says Tailscale wants to use a network extension, click **Open System Settings** and allow it there. If it asks about a VPN, click **Allow**. On Windows, a welcome window opens after the installation: click **Get Started**, then sign in. Don't install Tailscale on the other computer. That happens by itself when you connect it.
3. Install Orca on your main computer.
   - **Mac:** download it for [Apple silicon](https://github.com/stablyai/orca/releases/latest/download/orca-macos-arm64.dmg) or [Intel](https://github.com/stablyai/orca/releases/latest/download/orca-macos-x64.dmg). Apple menu → About This Mac shows which chip you have. Open the download, drag Orca to Applications, then open it from there.
   - **Windows:** download the [installer](https://github.com/stablyai/orca/releases/latest/download/orca-windows-setup.exe) and double-click it. After a few minutes, Orca opens by itself. From then on, open it with the Orca icon on your desktop.
   - If the download is slow or won't open, get the same files from Orca's own site: [Apple silicon](https://downloads.orca.dev/latest/orca-macos-arm64.dmg) · [Intel](https://downloads.orca.dev/latest/orca-macos-x64.dmg) · [Windows](https://downloads.orca.dev/latest/orca-windows-setup.exe).
4. The first time you open Orca, choose **Chat UI**, pick **Codex** as the default agent, and click **Continue** on the other pages. Then click **Install Codex**. When it's done, click **Sign in** and use your ChatGPT account on the page that opens. On Windows, that page may open behind Orca: click the browser icon highlighted on the taskbar.

   <picture>
     <source media="(max-width: 600px)" srcset="../docs/assets/guide/orca-first-mobile-en.webp" />
     <img src="../docs/assets/guide/orca-first-en.webp" width="100%" alt="The three things to click the first time you open Orca. 1: choose Chat UI, then click Continue. 2: pick Codex as the default agent, then click Continue on the pages that follow. 3: click Install Codex, and when it's done, click Sign in." />
   </picture>

5. Back in Orca, click the **Codex Chat** tab at the top and close the intro card with ×. You can ignore the other tabs. Say “hi” to Codex. If it replies, you're set. If you can't find this chat later, click **+** in the top tab bar, then **Codex**, to open a new one.
6. Send it this message:

   ```text
   Install HiveLAN, connect one computer, then walk me through a practice run: https://github.com/chenccc1001/HiveLAN
   ```

   If you're asked for approval along the way, allow it.

7. The first time, Codex needs a Tailscale key. With it, your main computer can create invitations for you. You'll only be asked for a new one when it expires.
   - Open the [Tailscale keys page](https://login.tailscale.com/admin/settings/keys). Sign in with the account you use for Tailscale on your main computer.
   - Find “API access tokens” and click “Generate access token”, leaving the other options at their defaults. Copy the key.
   - A window pops up on your main computer: “Click the box below and paste the key you just created. Keep it out of the chat.” Do just that. Click the box first, paste the key, then click **OK**.
8. Codex then asks whether the other computer is a Mac or a Windows PC. Tell it which one.
9. When the invitation window opens, see which of these fits you:
   - **Both are Macs signed in to the same Apple Account (Apple ID):** first go to the other Mac, press <kbd>⌘</kbd> + <kbd>Space</kbd>, search for `Terminal` and open it. Then come back, click **Copy invitation**, and paste it over there within two minutes.
   - **Anything else:** click **Save as a file** and a folder opens. The file in it is called “Invitation for worker computer a”. Take it to the other computer on a USB drive, or however you usually move files. Open it there and copy the whole line: <kbd>Ctrl</kbd> + <kbd>A</kbd>, then <kbd>Ctrl</kbd> + <kbd>C</kbd> (on a Mac, <kbd>⌘</kbd> + <kbd>A</kbd>, then <kbd>⌘</kbd> + <kbd>C</kbd>).
10. The invitation expires one hour after it's first created and works only once. It's for your own computer, so don't send it to anyone else.

**You're on track when you see the invitation window.**

<details>
<summary>Orca says “Couldn't install Codex”</summary>

Click **Try again** first. If it still won't download, use OpenAI's own installer.

If your main computer is a Mac:

1. Press <kbd>⌘</kbd> + <kbd>Space</kbd>, search for `Terminal` and open it. Paste the line below. If a “Paste Blocked” message appears, click **Paste Anyway**. Press <kbd>Return</kbd>, then wait until it ends with `Codex CLI … installed successfully.`

   ```bash
   ( if script=$(curl -qfsSL --connect-timeout 10 --max-time 30 https://chatgpt.com/codex/install.sh) && [ -n "$script" ]; then printf '%s\n' "$script" | CODEX_NON_INTERACTIVE=1 sh; else echo 'The Codex installer did not download. Check your internet connection and try again.' >&2; exit 1; fi )
   ```

2. Press <kbd>⌘</kbd> + <kbd>Q</kbd> to quit Orca, open it again, then click **Sign in**.

If your main computer is a Windows PC:

1. Click Start, search for `PowerShell` and open Windows PowerShell. Paste the line below and press <kbd>Enter</kbd>, then wait until it ends with `Codex CLI … installed successfully.`

   ```powershell
   $env:CODEX_NON_INTERACTIVE='1'; powershell -ExecutionPolicy ByPass -c "irm https://chatgpt.com/codex/install.ps1 | iex"
   ```

2. Close the Orca window. If it asks “Close Window?”, click **Close**. Open Orca again with the icon on your desktop, then click **Sign in**.

</details>

<details>
<summary>A window offers to install the “command line developer tools”</summary>

This can appear on either Mac if it's brand new. It says that the “git” command requires the command line developer tools. It's Apple's own prompt, because Orca uses one of these tools.

1. Click **Install**.
2. Click **Agree**.

It downloads and installs in the background, which takes a few minutes on a good connection. You don't need to wait, and the practice run works without it. When it says “The software was installed”, click **Done**. If you clicked **Cancel** the first time, the window will come back later.

</details>

<details>
<summary>The other computer already has Tailscale</summary>

- **It's a Mac.** Setup stops there without installing anything. If you still need that Tailscale, leave this Mac out for now. If you don't, click the Tailscale icon at the top right of the screen and choose **Quit**. Then open Finder → Applications and drag Tailscale to the Trash. If you're asked whether to remove its system extension too, agree. Then paste the same invitation again.
- **It's a Windows PC.** If Tailscale isn't signed in there yet, setup simply uses it. If it's already signed in, you'll be asked to log out first, even if it's the same account as on your main computer.

</details>

<details>
<summary>Nothing pastes</summary>

**You used Save as a file:** open the file, select everything and copy it. Then paste it into Terminal or PowerShell without adding any line breaks. Between two Macs, you can also send the file with AirDrop. (USB drives and AirDrop are not tested yet.)

**Both Macs use the same Apple Account:** copied text only lasts about two minutes. Open Terminal on the other Mac first. Then go back to your main computer, tell Codex “Send the invitation again”, click **Copy invitation**, and go straight over to paste it. If it still doesn't work, check that Bluetooth, Wi-Fi and Handoff are turned on on both Macs, or click **Save as a file** instead.

</details>

<br>

## Paste one line on the other computer

**If it's a Mac:**

1. On the other Mac, press <kbd>⌘</kbd> + <kbd>Space</kbd>, search for `Terminal` and open it.
2. Press <kbd>⌘</kbd> + <kbd>V</kbd> to paste the invitation. It fills several lines, which is normal. If a “Paste Blocked” message appears (some versions of macOS also say “Possible malware”), make sure the line came from your own main computer, then click **Paste Anyway**. Press <kbd>Return</kbd>.
3. When you see “Enter the login password for this Mac:”, type that password and press <kbd>Return</kbd>. Nothing shows up as you type. That's normal.
4. Wait while it shows “Downloading the connection software. This may take a few minutes.”, then “Joining the network…”, then “Turning on Remote Login…”. If the download is slow, you'll see “Still downloading the connection software after … seconds.”
5. Keep this Terminal window open until it says “Ready.” Then you can close it and go back to your main computer to check the progress.

**If it's a Windows PC:**

1. Click Start, search for `PowerShell` and open Windows PowerShell.
2. Press <kbd>Ctrl</kbd> + <kbd>V</kbd> to paste the invitation, then press <kbd>Enter</kbd>. It fills several lines, which is normal.
3. The screen dims and Windows asks, “Do you want to allow this app to make changes to your device?” Click **Yes**. Don't just press <kbd>Enter</kbd>: **No** is selected by default.

   <img src="../docs/assets/guide/uac-en.webp" width="380" alt="Windows asks, “Do you want to allow this app to make changes to your device?” Click Yes on the left. The blue No on the right is selected by default." />

4. A second window opens. It downloads and installs Git, Tailscale and remote login, about 250 MB in all, which can take over ten minutes on a slow connection. Leave both windows open. The second one closes by itself when it's done.
5. Once the first window says “Ready.”, go back to your main computer to check the progress.

**You're on track when it says “Ready. Check the progress on your main computer. You can close this window.”**

<details>
<summary>Windows shows a different message</summary>

Most messages tell you what to do, so just follow them. These need a little more explaining:

| You see | What to do |
|---|---|
| A warning: “You are about to paste text that contains multiple lines. …” | Click **Paste anyway**, then press <kbd>Enter</kbd>. |
| A lot of red text as soon as you paste | The invitation has extra line breaks in it, or you didn't copy all of it. Copy the whole invitation again, then paste it. |
| `& was unexpected at this time.` | This is Command Prompt. Close it, open Windows PowerShell as in step 1, and paste again. |
| “Nothing was installed. …” | You clicked **No**. Paste the invitation again and click **Yes** when Windows asks. |
| “Couldn't join. …” | Go back to your main computer and tell Codex you couldn't join. It gives you a new invitation. Paste that one here. |
| “Setup did not finish. …”, with more text below it | Do what it says and paste the same invitation once more. If this happens again, take a photo of the window and send it to Codex on your main computer. A new invitation won't help. |
| “This computer could not reach Tailscale. …” | Check this computer's internet connection. If it uses a proxy app, turn on the app's TUN mode. Then paste the same invitation again. |
| “Windows does not allow remote login with a work or school account. …” | Switch to a local administrator account on this computer, then paste the invitation again. |
| “Tailscale is signed in under a different name or account. …” | Click the up arrow (^) at the bottom right of the screen, then the Tailscale icon with nine dots. Click the account and choose Log out. Then paste the invitation again. |

</details>

<details>
<summary>Terminal on the Mac shows a different message</summary>

Most messages tell you what to do, so just follow them. These need a little more explaining:

| You see | What to do |
|---|---|
| “… Update to macOS 13.5 or later in Software Update, …” | Nothing is installed yet. Update this Mac to macOS 13.5 or later, then paste the invitation again. If the invitation is more than an hour old by then, ask Codex on your main computer for a new one. If this Mac can't be updated that far, use a different computer as the worker. |
| `Sorry, try again.` | That was the wrong password. Type this Mac's login password again and press <kbd>Return</kbd>. If this account never had one, set one as described in [the first step](#send-a-message-on-your-main-computer), then paste the invitation again. |
| “Open System Settings → General → Sharing and turn on Remote Login. …” | Do that, then go back to this Terminal window and press <kbd>Return</kbd>. It waits until you do. |
| “This needs administrator access. …” | The account you're using probably isn't an administrator. Log in to this Mac with one that is, then try again. |
| “Couldn't join. …” | Go back to your main computer and tell Codex you couldn't join. It gives you a new invitation. Paste that one here. |
| “This computer could not reach Tailscale. …” | Check this Mac's internet connection. If it uses a proxy app, turn on the app's TUN mode. Then paste the same invitation again. |
| “Tailscale is already installed on this computer. …” | See “The other computer already has Tailscale” above. |

</details>

<details>
<summary>Codex says it's pausing</summary>

Codex only pauses after waiting a long time. It asks you to look at the other computer (worker a). If that computer says Ready, come back and say “Continue”. If it says something else, tell Codex what it says. If it's still downloading or installing, wait until it says Ready before you come back, and don't restart it. If Codex isn't pausing, you don't need to reply. It keeps waiting by itself.

</details>

<br>

## Watch the first task start

1. Go back to the same chat on your main computer. Codex waits for the connection, sends the worker the files it needs, and checks whether it's signed in to Codex. You don't need to do anything.
2. The first time, you'll usually see a window called **Sign in to Codex for the worker computer**. The steps are explained below. It doesn't appear if that computer is already signed in to Codex.
3. After you sign in, a small window in the top-right corner asks you to click **Connect** in Orca. Do what it says, or follow the steps below. When it closes by itself, click **Back to app** at the top left, and wait in the chat until Codex says worker a is connected.
4. Codex then opens a new chat called **main-queen** and starts a practice task on its own: the worker looks at a practice folder and reports the filenames inside, without reading the files. The practice run counts toward the usage limits of the Codex account signed in on the worker.

**You're on track when it says worker a found 〈name〉 and the first task succeeded.** Here, “a” is your worker's name, and 〈name〉 is the randomly generated name of a practice card. It looks like this:

<img src="../docs/assets/guide/first-task-en.webp" width="560" alt="The main-queen chat in Orca. Worker a has listed the files in the practice folder. Codex gives the name of the card it found, says the first task succeeded, and invites you to say what you want done next." />

<details>
<summary>Your main computer shows “Sign in to Codex for the worker computer”</summary>

1. Click **Open sign-in page**. ChatGPT's sign-in page opens in the browser on your main computer.
2. Sign in with your own ChatGPT account and confirm. The worker uses this account, so its tasks count toward this account's usage limits.
3. When the page says “Signed in to Codex”, you can close it. A few seconds later, Codex carries on from there.

| You see | What to do |
|---|---|
| The page says “Sign-in could not be completed” | The other computer probably can't reach OpenAI. If it goes online through a proxy app, turn on the app's TUN mode (also called enhanced mode). Then tell Codex “Continue signing in”. |
| You closed the page, or it stopped loading | Tell Codex “Continue signing in”. It opens a new one. |
| Codex asks you to sign in on the other computer itself | On a Mac, open Terminal there. On a Windows PC, restart it first, then open PowerShell. Type `codex login`, press <kbd>Return</kbd> or <kbd>Enter</kbd>, and sign in on the page that opens. Then come back and say “Continue”. |

</details>

<details>
<summary>A small window in the top-right corner asks you to click Connect</summary>

Orca finds the computer you just connected by itself. It only needs one click from you.

<img src="../docs/assets/guide/connect-en.webp" width="100%" alt="The Remote hosts page in Orca's settings. 1: click the gear at the bottom left. 2: click Remote hosts on the left. 3: click Connect at the right end of the hive-a row. The small window at the top right lists the same steps." />

1. Click the gear at the bottom left of Orca. If a menu opens, choose **Settings**.
2. Click **Remote hosts** on the left.
3. Scroll down to the row named hive-a (“a” is your worker's name) and move your mouse over it. **Connect** appears on the right. Click it.

When the small window closes by itself, click **Back to app** at the top left to return to the chat. Orca still needs a while to get things ready on that computer. Wait until Codex says worker a is connected.

| You see | What to do |
|---|---|
| No row named hive-a | Click **Sync ~/.ssh/config** above the list. If it's still missing, click **Still missing hive-a** in the small window. It opens again. Follow what it says this time. |
| The row is called “工蜂 a” (“worker a”) | You connected it with an older version of HiveLAN. That's the right row, so click **Connect** there. |
| The small window covers what you need to click | Drag it aside by its edge. |
| The small window was closed by accident | Tell Codex “Continue”. |
| You click **Connect** and the row says **Error** with red text | It didn't connect. Make sure the other computer is on, online and awake. Then go back to the chat and do what Codex says. |

</details>

<details>
<summary>Codex says it can't reach worker a right now</summary>

Make sure the other computer is on, online and awake. If it has just restarted, type its login password there once. Then go back to the same chat and say “Continue”.

</details>

<details>
<summary>Five minutes have passed and nothing has come back</summary>

Ask **main-queen** “Why is there no result yet?” It checks where the worker is stuck. If it says the worker can't get online, check that computer's internet connection first. If it uses a proxy app, turn on the app's TUN mode (also called enhanced mode). Once the connection is back, the worker carries on by itself, so you don't need to send the task again. If you're asked to sign the worker in to Codex again, repeat the sign-in steps above.

</details>

From now on, [hand out tasks](../README_EN.md#everyday-tasks) in **main-queen**. **Files don't sync between your computers.** If a file is on your main computer, tell the queen where it is. It sends the worker a copy and brings the finished result back to your main computer's desktop. If your files are already on a worker that's a Mac, the last item below explains where to keep them. Any tools a task needs must already be installed on the worker. To add one more computer, say “Connect another computer.”

**After that computer restarts, it reconnects by itself. You don't need to connect it or sign in again.** The one exception is a Mac with FileVault turned on: after a restart, someone first has to type the login password on that Mac. A new installation of macOS 26 has FileVault on by default.

<details>
<summary>The other computer still falls asleep while plugged in, or you want its old sleep setting back</summary>

A sleeping computer can't take work. So joining sets it to stay awake while it's plugged in. The screen still turns off. Computers you connected with version 0.5 or earlier don't have this setting, so change it once yourself, as shown below. These are also the places to change it back:

- **Desktop Mac, such as a Mac mini.** On that Mac, open System Settings → Energy (Energy Saver on macOS 14 and earlier) and turn on “Prevent automatic sleeping when the display is off”. The screen still turns off.
- **Mac laptop.** Open System Settings → Battery, click **Options…** and turn on “Prevent automatic sleeping on power adapter when the display is off”. Keep it plugged in. It still goes to sleep when you close the lid.
- **Windows 11.** Open Settings → System → Power (Power & battery on a laptop). Open the section with “sleep” in its name and set sleep to **Never** for when the computer is plugged in.
- **Windows 10.** Open Settings → System → Power & sleep and set sleep to **Never** for when the computer is plugged in.

Keep a Windows laptop plugged in too, with the lid open. (On Macs, these settings were checked on macOS 15 and 27. On Windows, only Windows 11 on a PC without a battery was checked. Names may differ slightly on other versions.)

</details>

<details>
<summary>A Mac worker says it can't see your files or doesn't have permission</summary>

The worker gets in through Remote Login, and macOS may keep it out of Desktop, Documents and Downloads. Look at that Mac's screen first. If a window asks whether to allow access to a folder, click **Allow**. If there's no window, do one of these:

- **Keep the files somewhere else (recommended).** In Finder on that Mac, choose Go → Home. Make a new folder there, put the files in it, then tell Codex the folder's name.
- **Let the worker see them.** On that Mac, open System Settings → General → Sharing, click the ⓘ next to Remote Login, and turn on “Allow full disk access for remote users”. The worker can then see every file on that Mac.

(Checked on real Macs: with this permission, all three folders are visible. Whether a window appears without it is not tested yet.)

</details>

<br>

## What changes on the other computer

In short: **your main computer can control the other computer, and HiveLAN doesn't let the other computer control yours.** So only connect computers you control and trust.

**What the other computer (the worker) gets:**

- **Remote login is turned on.** It's a built-in system feature (technically, SSH) that lets another computer log in over the network. If a Windows PC doesn't have it, setup installs Microsoft's OpenSSH and only lets in connections from the Tailscale network.
- **Your main computer's key.** Setup adds one of your main computer's keys to the worker's list of who may log in. From then on, your main computer can log in without a password, run commands, and read and change files there. The original list is backed up first.
- **Tailscale, the connection software.** It runs in the background and lets the two computers find each other across routers. The worker joins your Tailscale network. Codex also turns off key expiry for it (Tailscale's rule that a computer has to sign in again after a while), so it stays connected.
- **A copy of Codex and a small HiveLAN program.** If that computer is a Mac that already has its own fairly recent Codex, HiveLAN uses that one instead. The worker's Codex sign-in is stored there too. One entry is added to your account's login settings (on Windows, to its PATH) so that new windows can find Codex (on Windows, after a restart). That entry is deleted when you remove the computer.
- **Git (Windows only).** It's only installed if it's missing. Orca and HiveLAN both need it.
- **AI at work.** When Codex does a task there, it may read and change files without asking you each time.
- **No sleeping while plugged in.** A sleeping computer can't take work. The screen still turns off. On battery, a laptop only stays awake for the first two hours after you connect it, which leaves time to send files, sign in and practice.

**What HiveLAN doesn't do:**

- **Workers can't log in to each other.** Each worker only receives your main computer's key, and no key to any other worker.
- **It doesn't turn on remote login on your main computer.** Workers don't get a key to it either.
- **Passwords and keys stay where they are.** You only type the other computer's password on that computer. The Tailscale key is only stored on your main computer.

**How to remove a computer:**

1. Wait until the worker has finished its tasks.
2. On your main computer, tell Codex “Remove worker a”, using your worker's name. Codex first disconnects Orca from that computer and deletes its row in Orca. Then it takes your main computer's key off that computer's login list and clears HiveLAN's settings there. Your project files stay in place.
3. Delete the device entry in Tailscale yourself, on the [Tailscale machines page](https://login.tailscale.com/admin/machines).
4. Remote login stays on, Tailscale and Git stay installed, and the computer still stays awake while plugged in ([change that back](#watch-the-first-task-start)). If you don't need remote login any more, turn it off:
   - **Mac:** turn off Remote Login in System Settings → General → Sharing.
   - **Windows:** go to Settings → Apps → Installed apps (Apps & features on Windows 10), click the ⋯ next to “OpenSSH” and choose **Uninstall**. If it isn't there, click Start, search for `Optional features`, and remove “OpenSSH Server” there. (The name “OpenSSH” was checked on Windows 11. “OpenSSH Server” hasn't been yet.)
5. Codex stays signed in on that computer too. If you're giving the computer to someone else, erase it first:
   - **Mac:** System Settings → General → Transfer or Reset.
   - **Windows:** Settings → System → Recovery → Reset this PC. On Windows 10, it's under Settings → Update & Security → Recovery.

If you've used an older version of HiveLAN, some access it set up, such as the shared key that let workers log in to each other, isn't removed automatically. The [security to-do list (Chinese)](../docs/03-安全待办.md) explains how to check.

<br>

## Update, switch computers or uninstall

**Update.** Turn on your workers and make sure they're online. Then tell Codex on your main computer:

```text
Update HiveLAN and my workers: https://github.com/chenccc1001/HiveLAN
```

It updates your main computer first, then each worker, and tells you when everything is done. If there's a newer Codex for the workers, that gets sent too. It's over 100 MB per worker, so give it a little time. Connected workers, keys and practice folders all stay, so there's nothing to connect again. If a worker couldn't be updated, Codex tells you which one. Once that computer is online, just ask again.

Now and then, Orca says the worker's Codex can be updated, and clicking the button ends in an error. Ignore it. HiveLAN updates the worker's Codex along with itself. The exception is a Mac that uses the Codex you had installed there yourself: keep updating that one as usual.

**Switch main computers.** On the old one, first [remove each worker](#what-changes-on-the-other-computer). On the new one, sign in to Tailscale with the same account and start from [the first step](#send-a-message-on-your-main-computer). Then paste a new invitation on each worker. (Not tested yet.)

**A worker's system was reinstalled.** Tell Codex “I reinstalled the system on worker a. Please connect it again.” It first deletes the old record on your main computer, then makes a new invitation with the same name. (Not tested yet.)

**Uninstall.** Do this on your main computer.

1. [Remove each worker](#what-changes-on-the-other-computer).
2. Tell Codex “Uninstall HiveLAN: <https://github.com/chenccc1001/HiveLAN>”. It deletes HiveLAN's programs, settings and keys. Your project files, Orca and Tailscale stay.
3. Revoke the key you created, on the [Tailscale keys page](https://login.tailscale.com/admin/settings/keys).
4. If your main computer is a Windows PC, the Git that was installed for you stays too, because Orca still needs it. If you stop using Orca one day, press <kbd>Windows</kbd> + <kbd>R</kbd>, type `%LOCALAPPDATA%\Programs`, press <kbd>Enter</kbd>, and delete the “Git” folder there. It isn't listed under Installed apps.

<br>

<details>
<summary>Install and uninstall steps for AI assistants (people can skip this)</summary>

Read [SKILL.md](SKILL.md) first. The install and uninstall commands are kept in one place only: the last part of the Chinese guide, [给 AI 助手的安装和卸载步骤](README.md#更新换电脑和卸载). Run them from there exactly as written.

</details>

<sub>The whole flow, from installation to the first task, passes automated runs on GitHub's temporary Macs and Windows machines, including mixed pairs, with stand-ins for the AI and the Tailscale account. Not yet tested end to end on real home computers.</sub>
