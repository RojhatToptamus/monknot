# Monknot 0.1.10

This release aligns and resizes images and video in Preview, shows PDF pages dimmed or dark, and shows HTML files as Safari does.

## Editing in Preview

- Centers or right-aligns paragraphs, headings, images, video and audio with Shift-Command-E and Shift-Command-R (Shift-Command-L for left), from the format bar, the block menu or the bar over an image. The file gets `<div align="center">` around those blocks, which GitHub shows the same way.
- Resizes an image or video by dragging the handles on its sides; double-clicking a handle returns it to its own size. The width is saved in the alt text, as in `![Chart|480](chart.png)`.

## PDFs

- Shows PDF pages as they are, dimmed, or dark with light text in the theme's colours, from a menu next to zoom in the PDF bar; moving through the menu previews each choice. View › PDF Pages and Settings › Appearance hold the same choice. The file is never changed.

## HTML files

- Runs a page's scripts in Preview and leaves its layout alone, so slide decks, tables and controls that scripts build now work, and the Content width setting no longer narrows the page. Styles, scripts and images load from inside the workspace folder.
- Shows HTML files over 4 MB, such as pages with embedded images, in Preview. Source still opens files up to 4 MB.
- Opens links from a page in a Monknot tab or in your browser instead of replacing the page, and opens `page.html#part` at that part.
- Keeps the scroll position, without a flash, when the file changes or you edit it in Source beside the page.

## Sidebar

- Clicking a file, in the file list or in Recents, opens it and keeps keyboard focus in the sidebar, so Command-C, Command-X, Command-V, Command-D and Command-Delete act on the file: Command-V puts a copied image in the note's folder instead of inside the note. Click in the note, or press Command-Down Arrow, to type in it.
- Clicking the empty space below the files also moves keyboard focus to the sidebar and selects nothing, so Command-V puts a copied image or file in the workspace's top folder.

## Writing assistance

- Shows a suggestion's hint below the line in Source when it would run past the edge of the text column, instead of cutting it off.
