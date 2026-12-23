# Translating Disbar

Thanks for helping! You can add a new language, finish one, or fix a sentence that reads badly. All of Disbar's text is in one file in this folder, [`Localizable.xcstrings`](Localizable.xcstrings), and translations come in as pull requests. You don't need Xcode.

Using an LLM or a coding agent is fine: point it at this page. **You still need to speak the language and read every sentence yourself** before you say it's ready.

Only want to fix a sentence or two? [Open an issue](https://github.com/stuible/disbar/issues/new) with the current text and what it should say.

## Steps

1. **Check that nobody else is on it.** Look through the [open issues and pull requests](https://github.com/stuible/disbar/issues?q=is%3Aopen%20label%3Alocalization) for your language. If there's one already, offer to help there.
2. **Start from the latest `main`** in your own fork.
3. **Add your language to `Localizable.xcstrings`,** in Xcode or in the file itself ([format](#the-file)). Mark every string `needs_review` for now.
4. **Check it.** This needs Python 3, and lists anything missing or broken:

   ```bash
   python3 scripts/strings_report.py Localization/Localizable.xcstrings
   ```
5. **Read every sentence.** Fix what sounds unnatural, then change the ones you've read to `translated`.
6. **Open a pull request** that changes only `Localizable.xcstrings`. Say whether you've read every translation and each one is correct and reads naturally. Partly finished translations are welcome: anything missing shows in English.

## Writing a good translation

- **Make it sound natural.** Translate what a sentence means, not word by word. Disbar's English is short and plain, so yours can be too.
- **Use macOS's own words.** For the names of settings and buttons in macOS, such as **Privacy & Security** or **Full Disk Access**, use exactly what macOS shows in your language, so people can find them. LLMs often get these wrong. To check, switch your Mac's language in **System Settings › General › Language & Region**.
- **Keep Disbar as Disbar.** Don't translate other apps' names either.
- **Keep the bold marks and line breaks.** `Click **Open Settings…**` becomes `Cliquez sur **Ouvrir les réglages…**`.
- **Read the comments.** Many strings have a `comment` that explains where they appear or what a placeholder is.

## The file

Each entry starts with the English text. Add your language under `localizations`, in alphabetical order by [language code](https://developer.apple.com/documentation/xcode/choosing-localization-regions-and-scripts), such as `fr`, `pt-BR` or `zh-Hant`:

```json
"Step %lld of 3" : {
  "comment" : "%lld is the number of the current setup step.",
  "localizations" : {
    "fr" : {
      "stringUnit" : {
        "state" : "needs_review",
        "value" : "Étape %lld sur 3"
      }
    }
  }
}
```

Don't change the English, the comments or other languages. Skip entries marked `"shouldTranslate" : false` or `"extractionState" : "stale"`. If a script writes the file, keep its formatting (two spaces, and ` : ` between a name and its value), so that the pull request shows only your changes.

### Placeholders

`%@` and `%lld` are filled in when Disbar runs. `%@` is text, such as an app's name, and `%lld` is a number. Every placeholder in the English has to be in your translation too, spelled exactly the same. A wrong one can crash the app.

If there are two and your language needs them in another order, number them by their place in the English. In `%@ and %lld more…`, the name is `%1$@` and the number is `%2$lld`, wherever you put them.

### Sentences with a count

Two sentences, both starting with `%@ and %lld more`, change with the number in many languages: “1 app”, “2 apps”. If yours does that, write the whole sentence once for each form:

```json
"fr" : {
  "variations" : {
    "plural" : {
      "one" : {
        "stringUnit" : {
          "state" : "needs_review",
          "value" : "%1$@ et %2$lld autre app ne sont pas fiables…"
        }
      },
      "other" : {
        "stringUnit" : {
          "state" : "needs_review",
          "value" : "%1$@ et %2$lld autres apps ne sont pas fiables…"
        }
      }
    }
  }
}
```

The [Unicode plural rules](https://www.unicode.org/cldr/charts/latest/supplemental/language_plural_rules.html) list the forms each language uses: `zero`, `one`, `two`, `few`, `many` and `other`. Always include `other`, and keep the number in every form, even `one`: Russian uses that form for 21 as well. If your language has no plural forms, as in Chinese or Japanese, add it like any other sentence.

## Seeing it in the app

This is optional, and does need Xcode ([requirements](../README.md#requirements)). Build Disbar with `./build.sh`, quit the Disbar you have open, and open the new build in your language:

```bash
open "$PWD/build/Disbar.app" --args -AppleLanguages "(fr)"
```

## What happens next

1. The translation is checked. If something needs fixing or is missing, you'll be asked about it in your pull request.
2. Once you've confirmed that every translation is correct, it gets the **translation verified** label.
3. You're credited in Disbar's history, as the author or a co-author of the change that adds it.

When Disbar's text changes later, new sentences show in English until someone translates them. You're welcome to, but you don't have to keep a language up to date.
