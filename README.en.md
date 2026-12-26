# Knihovníček.koplugin for KOReader

[Slovensky](README.md) · [Česky](README.cs.md) · **English**

### 📚 Borrow e-books from your library right on your e-reader. Works with Slovak and Czech libraries!

Borrow e-books from **Slovak and Czech libraries** (via Palmknihy) and have
them on your e-reader with a single tap – no computer, no cable, no copying
files around. Loans are downloaded straight into KOReader and tidied up
automatically once they expire.

Knihovníček.koplugin is a standalone plugin for [KOReader](https://koreader.rocks/). It needs
no server or computer: it talks to Palmknihy and the library catalogue
directly from the e-reader. If you have a PocketBook and don't use KOReader,
there is also a standalone app, [Knihovníček for PocketBook](https://github.com/misko903/knihovnicek).

What it does:

- **My loans** – your Palmknihy loans with their format, size and expiry date. The list
  opens without the internet too. Download, open or delete a book; one that has
  expired can be borrowed again,
- **Download new loans** – downloads all e-books you don't have yet and offers those
  you have deleted that have not expired. After a Wi-Fi dropout it goes on when the
  e-reader is online again,
- **Loans ending soon** – a notice in the plugin's menu three days before the end,
- **Delete expired books** – deletes the files of loans whose term has ended,
- **Search the library catalogue** – finds e-books by title or author and remembers
  the last searches (a long press edits one). A book shows its description, format
  and cover; books you already have are marked and, where the library tells it, you
  see how many of the allowed loans you have,
- **Borrow** – borrows the book from the library, waits until it appears in Palmknihy
  (usually about a minute) and downloads it,
- **For later** – a list of books to borrow another time (100 at most).

## Libraries

The plugin has a list of 331 Slovak and Czech libraries, the same one as
Knihovníček for PocketBook. Find yours by town or region, or enter the address
of its catalogue. You can have several: each keeps its own password, and you
switch between them in **My libraries** (a long press removes one).

| Catalogue | Search | Borrowing |
| --- | --- | --- |
| Tritius | yes | yes, with the Palmknihy e-mail and the library password |
| DaWinci | yes | yes, with the card number and password; the plugin shows the library's fee or terms first |
| ARL, Knihovny.cz | yes | on the library's website, the plugin shows a QR code for your phone |
| catalogues with an "I am not a robot" check | no | on the library's website, the plugin shows a QR code for your phone |

The plugin downloads newer lists of libraries from GitHub and accepts them only
when signed by the author.

The interface is available in Slovak, Czech and English, following the
KOReader language.

## Origin and credits

The original project [Neknihy](https://github.com/thalman/neknihy), which the
Palmknihy communication is based on, was created by **Tomáš Halman**
([@thalman](https://github.com/thalman)). This plugin was developed as part
of the fork [Neknihy NextGen](https://github.com/misko903/neknihy)
(fork author: misko903).

## Installation

1. Download `knihovnicek.koplugin.zip` from [Releases](../../releases), unzip it and copy the `knihovnicek.koplugin` folder into KOReader's `plugins` folder
   (Kobo: `.adds/koreader/plugins/`, Kindle: `koreader/plugins/`,
   PocketBook: `applications/koreader/plugins/`, Android:
   `koreader/plugins/` in the storage).
2. Restart KOReader. The plugin appears in the top menu
   (gear icon → **Tools** → **Knihovníček**).

## Updates

The plugin can update itself from the latest GitHub release: tap **Knihovníček →
Installed version**. It also checks automatically once a day (only when the
e-reader is already online); turn that off in **Settings → Check for updates
automatically**. It always asks before installing; KOReader must be restarted
after an update.

## Settings

In **Knihovníček → Settings** enter:

| Item | Meaning |
| --- | --- |
| Palmknihy e-mail / password | login to your Palmknihy account (needed for loans and downloads) |
| Download folder | `Knihovnicek` in KOReader's home folder by default |
| Library | the catalogue used for searching and borrowing |
| Card number | only for libraries with a DaWinci catalogue |
| Library password | optional password for the library catalogue (needed only for borrowing from the catalogue, not for searching or downloading); in Tritius catalogues the login name is taken from the Palmknihy e-mail, so the e-mail must be the same in the library and in Palmknihy |

> **The catalogue password is optional.** Without it the plugin still searches
> and downloads your loans, it just cannot borrow from the library.

Your credentials are stored as plain text in `knihovnicek.lua` in KOReader's
settings folder.

You can also turn on:

- **Delete expired books automatically** – whenever the file browser opens,
- **Download new loans automatically when online** – once after KOReader
  starts; the plugin never switches Wi-Fi on for this,

and you will find there:

- **Report a problem** – a QR code or a link to a form on GitHub with the e-reader model and
  versions filled in. The plugin sends nothing itself; the page is public, so do not
  write your password there,
- **Forget login** – deletes the logins to Palmknihy and all libraries, the search history
  and the list for later. Downloaded books stay.

## How to borrow e-books

You can borrow an e-book in the plugin or on your library's website; download such
a loan with **Download new loans**. Instructions for registering
and borrowing e-books (including linking your library account with Palmknihy)
can be found on your library's website.

## Limitations

The plugin currently:

- handles e-books only (KOReader does not play audiobooks),
- only searches ARL catalogues and Knihovny.cz; borrow on the library's website.

An active loan whose file you delete stays hidden until the loan expires,
so it is not downloaded by itself. You can download it again at the end of My loans.

## Development

The pure modules (all `nk_*.lua` except `nk_ui_*.lua`) and the flow of the
screens can be tested with LuaJIT, without KOReader:

```bash
luajit tests/run.lua
```

The real screens only run inside KOReader.
