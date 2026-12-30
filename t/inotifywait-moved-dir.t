#!/bin/sh

test_description='recursive watches follow directories that are moved'

. ./watch-common.sh
. ./sharness.sh

start_watch() {
    start_watcher inotifywait 'Watches established.' \
        --inotify --monitor --recursive --event create --format %w%f "$@"
}

# Events are handled in order, so once this one is reported, all earlier ones
# have been handled.
touch_and_wait() {
    touch "$1" && wait_for_line "$1" actual
}

mkdir one two
mv -T --exchange one two 2>/dev/null && test_set_prereq EXCHANGE

test_expect_success 'a directory is watched when it replaces one that was moved out' '
    mkdir -p site/live/css new/css &&
    start_watch site &&
    mv site/live old &&
    mv new site/live &&
    touch_and_wait site/ready &&
    touch_and_wait site/live/seen &&
    touch_and_wait site/live/css/seen &&
    kill -STOP "$watcher" &&
    mv site/live new &&
    mv old site/live &&
    touch site/live/back &&
    kill -CONT "$watcher" &&
    wait_for_line site/live/back actual
'

test_expect_success 'only the directory in place is reported after a rollback' '
    mkdir -p back/live/v1 next/v2 &&
    start_watch back &&
    mv back/live first &&
    touch back/copying &&
    mv next back/live &&
    touch_and_wait back/deployed &&
    mv back/live second &&
    touch back/copying-back &&
    mv first back/live &&
    touch_and_wait back/restored &&
    touch second/v2/hidden back/live/v1/seen &&
    touch_and_wait back/last &&
    printf "back/%s\n" copying deployed copying-back restored live/v1/seen last >expect &&
    test_cmp expect actual
'

test_expect_success 'a directory that comes back with another name is reported with it' '
    mkdir -p name/old/sub &&
    start_watch name &&
    mv name/old away &&
    touch name/between &&
    mv away name/new &&
    touch_and_wait name/ready &&
    touch name/new/seen name/new/sub/seen &&
    touch_and_wait name/last &&
    kill -STOP "$watcher" &&
    mv name/new away &&
    mv away name/again &&
    touch name/again/first name/again/sub/first &&
    kill -CONT "$watcher" &&
    touch_and_wait name/end &&
    printf "name/%s\n" between ready new/seen new/sub/seen last \
        again/first again/sub/first end >expect &&
    test_cmp expect actual
'

test_expect_success EXCHANGE 'the directory in place is watched after each exchange' '
    mkdir -p swap/live/a other/b &&
    start_watch swap &&
    mv -T --exchange other swap/live &&
    touch_and_wait swap/ready &&
    touch_and_wait swap/live/seen &&
    touch_and_wait swap/live/b/seen &&
    mv -T --exchange other swap/live &&
    touch_and_wait swap/again &&
    touch_and_wait swap/live/last &&
    touch_and_wait swap/live/a/last &&
    mkdir -p third/c && mv third swap/next &&
    touch_and_wait swap/new &&
    kill -STOP "$watcher" &&
    mv -T --exchange swap/live swap/next &&
    mv -T --exchange swap/live swap/next &&
    kill -CONT "$watcher" &&
    touch_and_wait swap/undone &&
    touch_and_wait swap/live/a/end &&
    touch_and_wait swap/next/c/end
'

test_expect_success EXCHANGE 'a parent can be renamed right after an exchange' '
    mkdir -p parent/old/live/a next/b &&
    start_watch parent &&
    mv -T --exchange next parent/old/live &&
    mv parent/old parent/new &&
    touch_and_wait parent/ready &&
    touch_and_wait parent/new/live/seen &&
    touch_and_wait parent/new/live/b/seen
'

test_expect_success 'a directory that left is not reported when it is replaced by a rename' '
    mkdir -p inside/live/v1 inside/new/v2 &&
    start_watch inside &&
    mv inside/live gone &&
    mv inside/new inside/live &&
    touch_and_wait inside/ready &&
    touch gone/v1/hidden &&
    touch_and_wait inside/live/v2/seen &&
    printf "inside/%s\n" ready live/v2/seen >expect &&
    test_cmp expect actual
'

test_expect_success 'a directory that left is not reported when another one arrives' '
    mkdir -p leave/v1/sub archive next/v2 &&
    start_watch leave &&
    mv leave/v1 archive &&
    mv next/v2 leave &&
    touch_and_wait leave/ready &&
    touch archive/v1/hidden archive/v1/sub/hidden &&
    touch_and_wait leave/v2/seen &&
    printf "leave/%s\n" ready v2/seen >expect &&
    test_cmp expect actual
'

test_expect_success 'a directory is watched after a rename from an excluded name' '
    mkdir filter &&
    start_watch filter --exclude "[.]tmp" &&
    mkdir -p filter/.tmp/sub &&
    touch_and_wait filter/ready &&
    mv filter/.tmp filter/new &&
    touch_and_wait filter/renamed &&
    touch_and_wait filter/new/seen &&
    touch_and_wait filter/new/sub/seen
'

test_expect_success 'a listed directory is reported where it is now' '
    mkdir -p listed other/dir/sub &&
    start_watch listed other/dir/sub &&
    mv other/dir listed/dir &&
    touch_and_wait listed/ready &&
    touch_and_wait listed/dir/sub/seen &&
    mv listed/dir other/dir &&
    touch_and_wait other/dir/sub/back &&
    kill -STOP "$watcher" &&
    mv other/dir/sub listed/sub &&
    touch listed/sub/first &&
    kill -CONT "$watcher" &&
    wait_for_line listed/sub/first actual
'

test_expect_success 'a listed directory is still reported when it comes back later' '
    mkdir -p tree away/dir/sub &&
    start_watch tree away/dir/sub &&
    mv away/dir tree/dir &&
    touch_and_wait tree/in &&
    mv tree/dir staging &&
    touch_and_wait tree/out &&
    mv staging away/dir &&
    touch_and_wait away/dir/sub/seen
'

test_expect_success 'events from before a move that is read late have the old path' '
    mkdir -p before/dir/sub &&
    start_watch before &&
    kill -STOP "$watcher" &&
    mkdir before/new &&
    touch before/dir/old before/dir/sub/old &&
    mv before/dir before/new/dir &&
    kill -CONT "$watcher" &&
    touch_and_wait before/ready &&
    touch_and_wait before/new/dir/seen &&
    touch_and_wait before/new/dir/sub/seen &&
    printf "before/%s\n" new dir/old dir/sub/old ready new/dir/seen new/dir/sub/seen >expect &&
    test_cmp expect actual
'

test_expect_success 'a symlink at the old path is not followed' '
    mkdir -p linked/dir/sub &&
    start_watch linked &&
    mv linked/dir moved &&
    ln -s ../moved linked/dir &&
    touch_and_wait linked/ready &&
    touch moved/hidden &&
    touch_and_wait linked/last &&
    printf "linked/%s\n" dir ready last >expect &&
    test_cmp expect actual
'

test_done
