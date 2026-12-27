#!/bin/bash
# Run from a clean checkout of main on the Mac that signs RippleType.
set -euo pipefail
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
repo=thecasualpenguin/RippleType
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
tag="v$version"
[[ "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || { echo "Invalid version $version"; exit 1; }
[[ "$(git branch --show-current)" == main && -z "$(git status --porcelain)" ]] || {
    echo "Commit the release changes on main before publishing."
    exit 1
}
case "$(git remote get-url --push origin)" in
    "https://github.com/$repo.git"|"https://github.com/$repo"|"git@github.com:$repo.git") ;;
    *) echo "Expected origin to point to $repo. Stopping."; exit 1 ;;
esac

revision="$(git rev-parse HEAD)"
github_login() {
    gh auth status --hostname github.com >/dev/null 2>&1 || gh auth login --hostname github.com --web --git-protocol https
}

bash test.sh
# Prefer the Mac's existing Git credentials. The release API also needs a gh login.
if ! GIT_TERMINAL_PROMPT=0 git push origin "$revision:refs/heads/main"; then
    github_login
    git -c credential.helper= -c 'credential.helper=!gh auth git-credential' push origin "$revision:refs/heads/main"
fi

# Package only the checked-in sources, without leftovers from local builds.
mkdir -p .build dist
source_dir="$(mktemp -d "$PWD/.build/release.XXXXXXXX")"
git archive "$revision" | tar -x -C "$source_dir"
bash "$source_dir/build.sh"
app="$source_dir/.build/RippleType.app"
codesign --verify --deep --strict "$app"
archive="dist/RippleType-$version.zip"
ditto -c -k --keepParent --norsrc "$app" "$archive"
unzip -tq "$archive"

github_login
git -c credential.helper= -c 'credential.helper=!gh auth git-credential' push origin "$revision:refs/tags/$tag"
gh release create "$tag" "$archive" --repo "$repo" --verify-tag --title "RippleType $version" \
    --notes "Download RippleType-$version.zip for Apple silicon (macOS 14+). Save your work and quit RippleType, then unzip and replace your previous copy. Your models and transcripts stay in their existing folders."
echo "Published $tag. To update this Mac, quit RippleType and copy the highlighted app over the installed copy."
open -R "$app"
