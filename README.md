# dictation.nvim

Practise your English listening with [dailydictation.com](https://dailydictation.com)
without leaving Neovim: hear a sentence, type it, and see what you got wrong.

This is an unofficial plugin, not affiliated with dailydictation.com. The idea comes from
[leetcode.nvim](https://github.com/kawre/leetcode.nvim).

```text
An Example Lesson
Sentence 3/12  ━━━━━━━━━━━━━━━━━━━━━━━━  2 done  ·  1.00x
Today: 37 sentences

She is feeding the ••• cat.

✗ Not quite. Fix the marked parts and try again.

Completed sentences
  2  It is cold outside.
  1  Anna opens the door.
──────────────────────────────────────────────────────────────
 <CR> check  <C-r> replay  <C-l> hint  <C-g> reveal  ...
she is feeding the odd cat
```

## Requirements

- Neovim 0.10 or newer (tested on 0.12, on Linux)
- [curl](https://curl.se)
- [mpv](https://mpv.io), to play the audio
- [yt-dlp](https://github.com/yt-dlp/yt-dlp), only for lessons based on YouTube videos

`:checkhealth dictation` tells you what is missing.

## Installation

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "tuankien03/dictation_nvim",
  main = "dictation",
  cmd = "Dictation",
  opts = {},
}
```

## Usage

Run `:Dictation`, then choose a topic and a lesson. The first sentence plays at once.
Type what you hear and press `<CR>`:

- **Correct:** the sentence is shown. Press `<CR>` again for the next one.
- **Not correct:** the words you got right are shown and the others stay hidden. Fix your
  answer and try again.
- **Nothing typed:** the sentence plays again.

Upper and lower case, punctuation and accents do not matter. Other spellings that the site
accepts, such as "she's" for "she is", are accepted here too.

In the list of lessons, `✓` means completed, `…` means started, and `[PRO]` means the lesson
needs an upgraded account on the website.

Your progress is saved. `:Dictation continue` takes you back to the last lesson.

## Keys

These work in the answer window, in insert and normal mode. `q` works in normal mode only,
in both windows.

| Key     | Action                                            |
| ------- | ------------------------------------------------- |
| `<CR>`  | Check the answer; once correct, go on             |
| `<C-r>` | Play the sentence again                           |
| `<C-l>` | Hint: uncover the first word that is still hidden |
| `<C-g>` | Show the whole sentence                           |
| `<C-n>` | Next sentence                                     |
| `<C-p>` | Previous sentence                                 |
| `<M-,>` | Slower                                            |
| `<M-.>` | Faster                                            |
| `q`     | Close the lesson                                  |

## Commands

| Command                                             | Action                                                |
| --------------------------------------------------- | ----------------------------------------------------- |
| `:Dictation` or `:Dictation topics`                 | Choose a topic and a lesson                           |
| `:Dictation continue`                               | Open the last lesson                                  |
| `:Dictation random`                                 | Choose a topic and open a random free lesson from it  |
| `:Dictation goto {n}`                               | Go to sentence `n`                                    |
| `:Dictation speed [{x}]`                            | Show the speed, or set it during a lesson (0.5 to 2)  |
| `:Dictation browser`                                | Open the lesson on the website                        |
| `:Dictation cookie`                                 | Log in (see below)                                    |
| `:Dictation cookie check`                           | Check that the login still works                      |
| `:Dictation cookie delete`                          | Log out; progress not sent yet is no longer sent      |
| `:Dictation sync`                                   | Send progress that has not reached the website yet    |
| `:Dictation refresh`                                | Clear the cached lists and lessons                    |
| `:Dictation check`, `replay`, `hint`, `reveal`, `next`, `prev`, `quit` | Same as the keys above             |

## Login

You can practise free lessons without an account. If you log in, the plugin also:

- marks the lessons you have completed on the website,
- continues from your position on the website, and sends your progress back,
- opens the lessons your account includes. Lessons that need an upgraded account stay
  closed if yours does not include them.

Login uses the cookie from your browser:

1. Log in to dailydictation.com in your browser and open any lesson.
2. Open the developer tools (`F12`), go to the **Network** tab and reload the page.
3. Click the first request, the page itself, and find **Cookie** under **Request Headers**.
4. Copy its whole value.
5. Run `:Dictation cookie`, paste the value and press `<CR>`. It is not shown on the screen.

The plugin checks the cookie with the site before saving it. When the login expires, do the
same again.

> [!WARNING]
> Anyone who has this cookie can use your account. Do not share it. It is stored unencrypted
> in `stdpath("data")/dictation/cookie` (usually `~/.local/share/nvim/dictation/cookie`), in
> a file that only your user can read.

## Progress on the website

The website keeps one position per lesson: "done up to this sentence". So the plugin sends
only the sentences you have done in a row from the first one. If you skip sentence 3, the
website stays at 2 until you do it. The plugin checks the website first, so that it does not
move your position back.

The top of the screen also shows how many sentences you have done today, by your computer's
date. Each sentence counts once, also when you practise a finished lesson again. Set
`daily_goal` to see how far you are from your goal.

During a lesson, the top of the screen shows `web: ok`, or `web: waiting` if something has not
been sent. Unsent progress is kept and sent later, for example when you open another lesson or
run `:Dictation sync`.

The plugin also reports that you are practising, at most once every 40 seconds and only when
you do something in a lesson, so that the website can count your active time. The total for
today is shown at the top, next to the number of sentences. Time spent offline is not added later.

## Configuration

These are the defaults. You only need to set what you want to change.

```lua
opts = {
  speed = 1.0,
  autoplay = true, -- play each sentence as soon as it is shown
  input_height = 4, -- height of the answer window
  daily_goal = nil, -- sentences a day, e.g. 150: shows 37/150 and tells you when it is reached
  mpv = "mpv",
  mpv_args = {}, -- extra arguments, e.g. { "--volume=80" }
  -- How long lists and lessons are cached, in seconds.
  -- account_list replaces list for the lists of lessons when you are logged in.
  cache_ttl = { list = 24 * 3600, account_list = 10 * 60, lesson = 7 * 24 * 3600 },
  keys = { -- false turns a key off
    submit = "<CR>",
    replay = "<C-r>",
    hint = "<C-l>",
    reveal = "<C-g>",
    next = "<C-n>",
    prev = "<C-p>",
    slower = "<M-,>",
    faster = "<M-.>",
    quit = "q",
  },
}
```

For example, to use `<C-h>` for hints:

```lua
opts = { keys = { hint = "<C-h>" } }
```

Some terminals send `<C-h>` for Backspace or Ctrl+Backspace. In those, that key will show a
hint instead of deleting text.

## Development

Run the tests from the project root:

```sh
nvim --clean --headless -l tests/run.lua
```

## License

[MIT](LICENSE). This covers the plugin only: the lessons and audio belong to their owners and
are not part of this repository.
