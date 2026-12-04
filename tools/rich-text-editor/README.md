# Rich text editor assets

`VikuRichTextEditor` bundles the HTML, CSS, generated JavaScript, and license
notices. Xcode and SwiftPM use those resources directly.

From this directory, install the pinned dependencies, run the preservation
tests, and regenerate the checked-in JavaScript and notices:

```sh
npm ci --ignore-scripts
npm test
npm run build
```

Commit the generated files with their source changes. Run
`swift test --package-path Packages/VikuRichTextEditor` from the repository
root to exercise the bundle and native bridge in WebKit.

The compatibility tests use representative Vikunja HTML and assert preserved
content and metadata across edits. The original spike and compatibility
inventory remain available on the local reference branch
`spike/tiptap-poc-DO-NOT-REMOVE`.
