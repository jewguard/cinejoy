# The store picture

AltStore, SideStore and Feather show `cinejoy-ios-screenshot-1.png` next to CineJoy. Every release copies it from here into its own files and its `altstore.json`.

It is the real start screen of the app, taken in the iPhone simulator with the site out of reach. A test refuses anything else in it, so nothing from the site can get into a release.

## Take it again

Only needed when the start screen or the logo of the app changes. The tests say so.

1. GitHub, Actions, Store picture, Run workflow. On a branch named `release/something` or `audit/something` it also starts by itself when the logo or the script changes.
2. Download `store-picture` from the run, unzip it and put the file here.
3. Push the branch and wait until every check is green.

Published releases never change, so a new picture reaches people with the next release.
