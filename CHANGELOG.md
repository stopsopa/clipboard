# Changelog

## [1.3.0](https://github.com/stopsopaorg/clipboard/compare/v1.2.0...v1.3.0) (2027-01-01)


### Features

* **editor:** join images, select areas and add review tools ([d29a6d7](https://github.com/stopsopaorg/clipboard/commit/d29a6d78f0b53e281628e19ddc7bd00fbbbe297d))
* **editor:** make every shape easy to select and resize ([02892a6](https://github.com/stopsopaorg/clipboard/commit/02892a6b29e77bd7b4be7e4f0632c6a0d0e8f56c))
* **editor:** show the key of each tool under its icon ([c0ba4bb](https://github.com/stopsopaorg/clipboard/commit/c0ba4bb46a2986f71b776fff83537f1bd4cf6d3f))


### Bug Fixes

* **editor:** keep the image in sight while dragging at the edge ([4923cc2](https://github.com/stopsopaorg/clipboard/commit/4923cc27a27f35beaaca2874538f89945fab68c9))
* **editor:** keep the whole image in view while rotating ([0511e04](https://github.com/stopsopaorg/clipboard/commit/0511e04a1e439dfad32126c817de7f6377886c4e))
* **editor:** wrap the text while its box is made smaller ([a0ec539](https://github.com/stopsopaorg/clipboard/commit/a0ec539fc8711a3aea015c9e3e0aecf6b54f232c))
* **editor:** write Enter and Esc instead of their symbols ([6b39bba](https://github.com/stopsopaorg/clipboard/commit/6b39bba563ac90e16cab33198d9b510cdbaffa91))
* show tooltips almost immediately ([36425e3](https://github.com/stopsopaorg/clipboard/commit/36425e378f929067265a3a4dcbbf0cc722e79d72))

## [1.2.0](https://github.com/stopsopaorg/clipboard/compare/v1.1.0...v1.2.0) (2026-12-29)


### Features

* **test:** skip pasteboard tests where no pasteboard is available ([351ca8c](https://github.com/stopsopaorg/clipboard/commit/351ca8c3787c3da380cff51fd0ed9afa1ff05bc3))

## [1.1.0](https://github.com/stopsopa/clipboard/compare/v1.0.1...v1.1.0) (2026-12-28)


### Features

* **editor:** show the result and original size in bytes too ([0e5e99e](https://github.com/stopsopa/clipboard/commit/0e5e99ec466d33394f3944e99fc8a9b63b87d3ee))


### Bug Fixes

* **editor:** let the size slider go down to 1 pixel ([7b0fd4a](https://github.com/stopsopa/clipboard/commit/7b0fd4a05b268b82e13b8b38da450cceccbc087a))
* **floating:** keep the image window where it was dragged ([4c44f86](https://github.com/stopsopa/clipboard/commit/4c44f8666e73be2bd38f4063e274d125d55098f1))
* **floating:** show the hand over the bar and the resize cursor over the handle ([2a7a4f2](https://github.com/stopsopa/clipboard/commit/2a7a4f2b86d1c77b18902ebdc1e804be9a3ed1fc))
* **popup:** paste into the last used app when this app is the active one ([cc1e8bd](https://github.com/stopsopa/clipboard/commit/cc1e8bd05b6ad9970f07020e417564d440f811e3))

## [1.0.1](https://github.com/stopsopa/clipboard/compare/v1.0.0...v1.0.1) (2026-12-27)


### Bug Fixes

* **popup:** show the paste menu of an image over the paste section of its row ([536d64c](https://github.com/stopsopa/clipboard/commit/536d64c219039e15935f99e01022873dd6af5b87))

## [1.0.0](https://github.com/stopsopa/clipboard/compare/v0.8.0...v1.0.0) (2026-12-24)


### ⚠ BREAKING CHANGES

* **database:** a history file with permissions other than owner only (for example 644) is no longer opened. Run chmod 600 on it, or press "Fix Permissions" in the window which appears.

### Features

* **app:** let only one Clipboard run at a time ([e554e2b](https://github.com/stopsopa/clipboard/commit/e554e2bbc2798eb07ea7b971e94cdce05ee4b0dc))
* **database:** refuse a history file which other users can open ([6ecce43](https://github.com/stopsopa/clipboard/commit/6ecce436201da9d2a42c3f57c6cba66e8136e628))
* **editor:** add WebP to the formats of the image editor ([1576172](https://github.com/stopsopa/clipboard/commit/1576172224c2f914aad05922cef9410d6925e8bf))
* **picker:** add a colour picker with a loupe and colour items in the history ([dcc1015](https://github.com/stopsopa/clipboard/commit/dcc10157455fe1d7571278849a79a83f975eb448))
* **picker:** make the whole row of a colour open the menu of notations ([d7f4425](https://github.com/stopsopa/clipboard/commit/d7f4425b6949f96f55757e375ae63770aad9bf54))
* **popup:** add a GitHub link to the homepage in the footer of the history window ([5a87147](https://github.com/stopsopa/clipboard/commit/5a87147f3caa1769e8c572672b60d2601187c341))


### Bug Fixes

* **editor:** let Esc in the text tool give up the text instead of closing the editor ([25e1faa](https://github.com/stopsopa/clipboard/commit/25e1faa1206855ce47e185251ec2ce5d3580e910))
* **picker:** pop the crosshair cursor only when the colour picker has pushed it ([8835a75](https://github.com/stopsopa/clipboard/commit/8835a75fed5ec750cf73dc792b7119ef500d1889))
* **preview:** show the resize cursor over the grip of the preview window ([9233f4c](https://github.com/stopsopa/clipboard/commit/9233f4c5bd0b2d4fa015e647863b91fe3af12899))
* **settings:** stop the crash on a huge or infinite timeout of a script ([e10ca74](https://github.com/stopsopa/clipboard/commit/e10ca74f554c75c1ecf59a45bea87a952f382240))

## [0.8.0](https://github.com/stopsopa/clipboard/compare/v0.7.0...v0.8.0) (2026-12-23)


### Features

* **preview:** add a resize grip to the bottom right corner of the preview window ([5e69e96](https://github.com/stopsopa/clipboard/commit/5e69e96396eef59a669d02b4eded19cdf92e5216))
* **preview:** make the preview window movable and pinnable ([247a5c2](https://github.com/stopsopa/clipboard/commit/247a5c23af648869afee76c6e692e662ccb38bb3))

## [0.7.0](https://github.com/stopsopa/clipboard/compare/v0.6.0...v0.7.0) (2026-12-22)


### Features

* **popup:** add a menu next to the sort order to show all items, text only or without text ([4287a2a](https://github.com/stopsopa/clipboard/commit/4287a2aaba0cfe79fce3b8cf1981e1bafa1fb4fa))
* **settings:** make the settings window as tall as the content of the selected tab ([e318385](https://github.com/stopsopa/clipboard/commit/e31838529da3cc9ecc025b17dd6a8d2d61b1d67a))

## [0.6.0](https://github.com/stopsopa/clipboard/compare/v0.5.0...v0.6.0) (2026-12-22)


### Features

* **cpavif:** find the stored image when its cpavif_ text is copied, and drop the quality setting ([41d4f86](https://github.com/stopsopa/clipboard/commit/41d4f8661b49621a5d89f392e207dbb654be5bf0))
* **editor:** close the image editor with esc ([2ad5e0e](https://github.com/stopsopa/clipboard/commit/2ad5e0eecc321ebfe490537fe95f387ff6d21089))
* **popup:** show the mime type on the right of the tab bar in the preview of a text ([3167863](https://github.com/stopsopa/clipboard/commit/31678634181e578af62e509eb967c1a8b1f0718e))
* **settings:** keep the settings in ~/.clipboard/config.yaml and make the dark theme the default ([8cdce2b](https://github.com/stopsopa/clipboard/commit/8cdce2b8e11d0ccc92399d31104643d320bc964c))
* **settings:** show file paths with ~ and add buttons which copy them short or absolute ([77b4424](https://github.com/stopsopa/clipboard/commit/77b442495026962b4a6788ba37657204c3074325))
* **settings:** show the tooltip of the copy path buttons at once and light them up under the mouse ([a9a454a](https://github.com/stopsopa/clipboard/commit/a9a454ad7f0cf1880ad8f3ada391f581f2fdf9a3))
* **settings:** watch the settings file instead of polling it, with a switch and a log in settings ([96d82c6](https://github.com/stopsopa/clipboard/commit/96d82c6d86f517c9cc6b114f64f4932d513bd3b8))
* **transformers:** add a script which replaces em dashes with hyphens ([9aae1a9](https://github.com/stopsopa/clipboard/commit/9aae1a9a678a79db442c3e2cd0051ef0acbd1371))
* **transformers:** keep script paths with ~ in settings and show how to register the em dash script ([5ae3abd](https://github.com/stopsopa/clipboard/commit/5ae3abd7de6d8d752c2d0e13c2d01b726c2e59a2))

## [0.5.0](https://github.com/stopsopa/clipboard/compare/v0.4.0...v0.5.0) (2026-12-22)


### Features

* **popup:** open settings straight from the gear and move quit to the general tab of settings ([efbf414](https://github.com/stopsopa/clipboard/commit/efbf414109138efc0f185015ff52abdb30dc8661))
* **release:** add README.txt with the xattr command to the dmg ([7cd5019](https://github.com/stopsopa/clipboard/commit/7cd5019f83157e84f6a2d8839804a6aa5eca7fd7))
* **settings:** open the settings window larger and remember its size and position ([7bbde8a](https://github.com/stopsopa/clipboard/commit/7bbde8a46800bf9278cb8b9647003d8276ead974))


### Bug Fixes

* **settings:** add a gap between the title bar and the tab bar of the settings window ([5f2a1d0](https://github.com/stopsopa/clipboard/commit/5f2a1d07bc1eb1430f11136d6196a06109ee48c7))

## [0.4.0](https://github.com/stopsopa/clipboard/compare/v0.3.0...v0.4.0) (2026-12-22)


### Features

* **cpavif:** make the preview of a copied image twice as large and remember its size ([2df5cc4](https://github.com/stopsopa/clipboard/commit/2df5cc4b4312779856e051299deaff501f23c173))
* **popup:** show a text rendered as markdown in a second tab of the preview ([cb3b9e9](https://github.com/stopsopa/clipboard/commit/cb3b9e9b671bba0673e6cf046f47474361fa01bf))
* **popup:** split each row into paste, preview and edit sections ([27e8c2d](https://github.com/stopsopa/clipboard/commit/27e8c2da55bf447ceaf1a5f4ebfaf5e3769e9428))

## [0.3.0](https://github.com/stopsopa/clipboard/compare/v0.2.0...v0.3.0) (2026-12-22)


### Features

* add an image editor which saves versions of an image ([8ea6e18](https://github.com/stopsopa/clipboard/commit/8ea6e18137c0d00bbf754428fd1a0dc3932ea0cd))
* **cpavif:** keep the preview of a copied image open until it is closed ([9833e58](https://github.com/stopsopa/clipboard/commit/9833e58dda043f991a7d5b6d2911cd82aaff7713))
* **editor:** compare the edited image with the encoded result using a draggable bar ([5271aa0](https://github.com/stopsopa/clipboard/commit/5271aa0dd94008f73a31ae99ebba11b67aec60f3))
* **editor:** remember the size and place of the editor window ([26718f0](https://github.com/stopsopa/clipboard/commit/26718f04d26403103c3c4a95034f6b536d27b95d))
* paste images also as cpavif_ text and turn copied cpavif_ text into images ([199727f](https://github.com/stopsopa/clipboard/commit/199727fa01d97b4293c81fbf34117c90c25e1fa0))
* **popup:** ask how to paste an image: as an image, a file path or cpavif_ text ([dca116b](https://github.com/stopsopa/clipboard/commit/dca116b6fd43929c4071761eb15dde1d15add71c))


### Bug Fixes

* **cpavif:** write the text with digits and letters only, so a double click selects all of it ([d21786f](https://github.com/stopsopa/clipboard/commit/d21786f6e40ff9fd32e659c20c5648f53d08fb5f))

## [0.2.0](https://github.com/stopsopa/clipboard/compare/v0.1.0...v0.2.0) (2026-12-22)


### Features

* add an app icon and use the same icon in the menu bar ([391b69a](https://github.com/stopsopa/clipboard/commit/391b69a456bd82609b81c74541574a95fc5fae13))
* **popup:** delete items, preview with one click and paste with a double click ([92acf58](https://github.com/stopsopa/clipboard/commit/92acf58f21660744a86e187575782bac4027528a))
* **popup:** show the version of the app next to the gear icon ([316ebe8](https://github.com/stopsopa/clipboard/commit/316ebe84110e435cfa15fb4df6d9256cb1c1cc0b))
* **settings:** add a theme setting with a dark theme ([e6e4b4b](https://github.com/stopsopa/clipboard/commit/e6e4b4ba1c581b4c5627e1be76a410963894d850))


### Bug Fixes

* **popup:** keep the selected item after a click below the last row ([4338818](https://github.com/stopsopa/clipboard/commit/433881857c29c7b7207500634edefdbe4ca80f21))
* **popup:** make buttons easier to hit and even out the margins of the selection ([43db74e](https://github.com/stopsopa/clipboard/commit/43db74e02a7fa97624e1d5ab0410a33ace807a59))

## 0.1.0 (2026-12-22)


### Features

* add clipboard history with search, image previews and transformer scripts ([f29d1b2](https://github.com/stopsopa/clipboard/commit/f29d1b24e9b4bdde1efe96a2748802cb8202e1b3))
* **popup:** add a resize handle in the bottom right corner of the window ([d36b98f](https://github.com/stopsopa/clipboard/commit/d36b98f3a8b5ef6e7b53dfc80c216dc6b662e7b8))
* **popup:** quit the app from the gear menu in the bottom left corner ([6f0d41e](https://github.com/stopsopa/clipboard/commit/6f0d41e58e869da5569f93f44411845ed4a2aac6))


### Bug Fixes

* **settings:** keep a single extension in the name of a new database file ([b4f9190](https://github.com/stopsopa/clipboard/commit/b4f91905262d46606244832d2762cd9cefb045d1))
