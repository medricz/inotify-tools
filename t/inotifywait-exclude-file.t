#!/bin/sh

test_description='@<file> excludes a directory from recursive watches'

. ./watch-common.sh
. ./fanotify-common.sh
. ./sharness.sh

fanotify_supported && test_set_prereq FANOTIFY

start_watch() {
    start_watcher inotifywait 'Watches established.' \
        --inotify --timeout 2 --event CREATE --recursive "$@"
}

# /proc/<pid>/fdinfo lists inotify watches on Linux; FreeBSD and other
# libinotify platforms have no equivalent, so the count checks are optional.
[ -d /proc/self/fdinfo ] && test_set_prereq PROC_FDINFO

# Number of inotify watches held by the running watcher.
watched_dirs() {
    cat /proc/"$watcher"/fdinfo/* 2>/dev/null | grep -c '^inotify wd:'
}

# Without /proc/<pid>/fdinfo (e.g. FreeBSD with libinotify) the count is
# skipped. The event checks still fail if a watched excluded directory
# reports its events, but a watch that is kept and merely filtered would go
# unnoticed there: there is no portable way to query the kernel watch list.
check_watched_dirs() {
    if test_have_prereq PROC_FDINFO; then
        test "$(watched_dirs)" -eq "$1"
    fi
}

# Events are handled in order, so once this one is reported, the watches for
# all earlier directories are settled.
touch_and_wait() {
    touch "$1" && wait_for_line "$1" actual
}

test_expect_success 'relative @<dir> is not watched recursively' '
    mkdir -p tree/keep tree/skip &&
    start_watch tree @tree/skip &&
    check_watched_dirs 2 &&
    touch tree/skip/hidden &&
    touch tree/keep/seen &&
    finish_watch 0 &&
    printf "tree/keep/ CREATE seen\n" >expect &&
    test_cmp expect actual
'

test_expect_success 'absolute @<dir> is not watched recursively' '
    mkdir -p "$PWD/abs/keep" "$PWD/abs/skip" &&
    start_watch "$PWD/abs" "@$PWD/abs/skip" &&
    check_watched_dirs 2 &&
    touch abs/skip/hidden &&
    touch abs/keep/seen &&
    finish_watch 0 &&
    printf "%s/abs/keep/ CREATE seen\n" "$PWD" >expect &&
    test_cmp expect actual
'

test_expect_success 'an explicitly included directory is watched despite @<dir>' '
    mkdir -p explicit/keep explicit/skip &&
    start_watch explicit @explicit/skip explicit/skip &&
    check_watched_dirs 3 &&
    touch explicit/skip/seen &&
    finish_watch 0 &&
    printf "explicit/skip/ CREATE seen\n" >expect &&
    test_cmp expect actual
'

test_expect_success 'recreated @<dir> stays unwatched' '
    mkdir -p again/skip &&
    start_watch --monitor --format %w%f again @again/skip &&
    rmdir again/skip &&
    mkdir again/skip &&
    touch_and_wait again/created &&
    check_watched_dirs 1 &&
    touch again/skip/hidden &&
    touch_and_wait again/last &&
    printf "again/%s\n" skip created last >expect &&
    test_cmp expect actual
'

test_expect_success 'moved-in @<dir> is not watched, also below a new parent' '
    mkdir -p moved incoming/skip incoming/sub/skip &&
    start_watch --monitor --format %w%f moved @moved/skip/ @moved/sub/skip &&
    mv incoming/skip incoming/sub moved/ &&
    touch_and_wait moved/created &&
    check_watched_dirs 2 &&
    touch moved/skip/hidden moved/sub/skip/hidden &&
    touch_and_wait moved/sub/last &&
    printf "moved/%s\n" created sub/last >expect &&
    test_cmp expect actual
'

test_expect_success 'explicitly included paths are watched again despite @<dir>' '
    mkdir -p both/skip both/parent/keep incoming/parent/keep &&
    start_watch --monitor --format %w%f both @both/skip both/skip \
        @both/parent ./both/parent/keep &&
    rm -r both/skip both/parent &&
    mkdir both/skip &&
    mv incoming/parent both/ &&
    touch_and_wait both/created &&
    touch_and_wait both/skip/last &&
    touch_and_wait both/parent/keep/last
'

test_expect_success 'only the listed path in a recreated @<dir> is reported' '
    mkdir -p part/skip/sub/keep incoming/other incoming/sub/other incoming/sub/keep/in &&
    start_watch --monitor --format %w%f part @part/skip part/skip/sub/keep &&
    rm -r part/skip &&
    mkdir part/skip &&
    touch_and_wait part/recreated &&
    mv incoming/other incoming/sub part/skip/ &&
    touch_and_wait part/filled &&
    mv part/skip/other part/skip/renamed &&
    touch part/skip/hidden part/skip/renamed/hidden part/skip/sub/other/hidden &&
    touch_and_wait part/skip/sub/keep/in/seen &&
    mv part/skip part/old &&
    touch_and_wait part/old/renamed/last &&
    printf "part/%s\n" skip recreated filled skip/sub/keep/in/seen old/renamed/last >expect &&
    test_cmp expect actual
'

test_expect_success 'only the listed paths in a directory moved to @<dir> are reported' '
    mkdir -p swap/skip/keep incoming/swap/keep incoming/swap/other beside &&
    touch swap/skip/file &&
    start_watch --monitor --format %w%f swap @swap/skip \
        swap/skip/file "$PWD/swap/skip/keep" swap/skip/../../beside &&
    rm -r swap/skip &&
    mv incoming/swap swap/skip &&
    touch_and_wait swap/moved &&
    touch swap/skip/hidden swap/skip/other/hidden &&
    touch_and_wait swap/skip/file &&
    touch_and_wait swap/skip/keep/last &&
    mkdir beside/new && wait_for_line swap/skip/../../beside/new actual &&
    touch_and_wait swap/skip/../../beside/new/last &&
    ! grep "/hidden$" actual
'

test_expect_success 'the rest of @<dir> is still not reported after it was somewhere else' '
    mkdir -p rolled/skip/keep incoming/rolled/keep incoming/rolled/other &&
    start_watch --monitor --format %w%f rolled @rolled/skip rolled/skip/keep &&
    rm -r rolled/skip &&
    mv incoming/rolled rolled/skip &&
    touch_and_wait rolled/created &&
    mv rolled/skip rolled-out &&
    touch_and_wait rolled/left &&
    mv rolled-out rolled/skip &&
    touch_and_wait rolled/returned &&
    touch rolled/skip/other/hidden &&
    touch_and_wait rolled/skip/keep/last &&
    ! grep "/hidden$" actual
'

test_expect_success 'a directory from @<dir> is reported after it replaced another one' '
    mkdir -p deploy/skip/keep deploy/live incoming/deploy/other &&
    start_watch --monitor --format %f deploy @deploy/skip deploy/skip/keep &&
    rm -r deploy/skip &&
    mv incoming/deploy deploy/skip &&
    touch deploy/built && wait_for_line built actual &&
    mv deploy/skip deployed &&
    touch deploy/packed && wait_for_line packed actual &&
    mv deploy/live replaced &&
    mv deployed deploy/live &&
    touch deploy/live/other/last && wait_for_line last actual
'

test_expect_success 'a directory from @<dir> is reported after the next one took its place' '
    mkdir -p rotate/skip/keep rotate/live incoming/rotate/other away/next &&
    start_watch --monitor --format %f rotate @rotate/skip rotate/skip/keep &&
    rm -r rotate/skip &&
    mv incoming/rotate rotate/skip &&
    touch rotate/built && wait_for_line built actual &&
    mv rotate/skip packed &&
    mv away/next rotate/skip &&
    mv rotate/live rotated &&
    mv packed rotate/live &&
    touch rotate/live/other/last && wait_for_line last actual
'

test_expect_success 'two moves that look like a rename to @<dir> do not hide events' '
    mkdir -p moves/other moves/skip/keep away/new incoming/moves/lib &&
    start_watch --monitor --format %f moves @moves/skip moves/skip/keep &&
    rm -r moves/skip &&
    mv incoming/moves moves/skip &&
    touch moves/created && wait_for_line created actual &&
    mv moves/skip/lib moves/lib &&
    rm -r moves/skip &&
    touch moves/removed && wait_for_line removed actual &&
    mv moves/lib away/lib &&
    mv away/new moves/skip &&
    mv moves/other away/other &&
    mv away/lib moves/lib &&
    touch moves/back && wait_for_line back actual &&
    touch moves/lib/last && wait_for_line last actual
'

test_expect_success 'a directory from @<dir> is reported if a filter hides that it was renamed' '
    mkdir -p filtered/skip/keep incoming/filtered/other &&
    start_watch --monitor --include "[.]txt$" --format %f filtered @filtered/skip filtered/skip/keep &&
    rm -r filtered/skip &&
    mv incoming/filtered filtered/skip &&
    touch filtered/created.txt && wait_for_line created.txt actual &&
    kill -STOP $watcher &&
    test_when_finished "kill -CONT $watcher" &&
    mv filtered/skip filtered/live &&
    touch filtered/live/other/renamed.txt &&
    mv filtered/live filtered/final &&
    kill -CONT $watcher &&
    wait_for_line renamed.txt actual &&
    touch filtered/final/other/last.txt && wait_for_line last.txt actual
'

queue_limit=/proc/sys/fs/inotify/max_queued_events
[ -r $queue_limit ] && test_set_prereq QUEUE_LIMIT

test_expect_success QUEUE_LIMIT 'a directory from @<dir> is reported if its move can be missing' '
    mkdir -p flood/skip/keep incoming/flood/other &&
    start_watch --monitor --format %f flood @flood/skip flood/skip/keep &&
    rm -r flood/skip &&
    mv incoming/flood flood/skip &&
    touch flood/created && wait_for_line created actual &&
    kill -STOP $watcher &&
    test_when_finished "kill -CONT $watcher" &&
    seq -f "flood/%.0f" "$(cat "$queue_limit")" | xargs touch &&
    mv flood/skip/other flood/live &&
    kill -CONT $watcher &&
    sleep 1 &&
    touch flood/live/last && wait_for_line last actual
'

mkdir ex1 ex2 && mv --exchange -T ex1 ex2 2>/dev/null && test_set_prereq EXCHANGE

test_expect_success EXCHANGE 'directories from @<dir> are reported after they were exchanged' '
    mkdir -p traded/skip/keep traded/live incoming/traded incoming/next &&
    start_watch --monitor --format %f traded @traded/skip traded/skip/keep &&
    mv --exchange -T traded/skip traded/live &&
    rm -r traded/skip &&
    mkdir traded/skip && touch traded/created && wait_for_line created actual &&
    mkdir traded/skip/web traded/skip/dist &&
    touch traded/built && wait_for_line built actual &&
    mv --exchange -T traded/live traded/skip/web &&
    touch traded/live/first && wait_for_line first actual &&
    mv --exchange -T incoming/traded traded/live &&
    touch traded/packed && wait_for_line packed actual &&
    mv traded/skip/dist traded/live/new &&
    mv incoming/next traded/skip/next &&
    touch traded/live/new/last && wait_for_line last actual
'

test_expect_success 'a listed symlink in a recreated @<dir> can have a new target' '
    mkdir -p link/skip/1/keep incoming/link/2/keep &&
    ln -s 1 link/skip/now && ln -s 2 incoming/link/now &&
    start_watch --monitor --format %w%f link @link/skip link/skip/now/keep &&
    rm -r link/skip &&
    mv incoming/link link/skip &&
    touch_and_wait link/created &&
    touch_and_wait link/skip/2/keep/last
'

test_expect_success 'listed paths match @<dir> through absolute names, .. and symlinks' '
    mkdir -p mixed/other mixed/abs/keep mixed/dot/keep mixed/link/keep mixed/in \
        new/abs/keep new/dot/keep new/link/keep new/in/keep real/skip &&
    ln -s mixed alias && ln -s real root && ln -s ../other mixed/in/keep &&
    start_watch --monitor --format %w%f mixed @mixed/abs "$PWD/mixed/abs/keep" \
        @mixed/dot mixed/other/../dot/keep @mixed/link alias/link/keep \
        @mixed/in mixed/in/keep root @root/skip real/skip &&
    rm -r mixed/abs mixed/dot mixed/link mixed/in real/skip &&
    mv new/* mixed/ &&
    mkdir real/skip &&
    touch_and_wait mixed/created &&
    touch_and_wait mixed/abs/keep/last &&
    touch_and_wait mixed/dot/keep/last &&
    touch_and_wait mixed/link/keep/last &&
    touch_and_wait mixed/in/keep/last &&
    touch_and_wait root/skip/last
'

test_expect_success '@<dir> stays unwatched if a listed path only passes through it' '
    mkdir -p past/skip past/other &&
    start_watch --monitor --format %w%f past @past/skip past/skip/../other &&
    rmdir past/skip &&
    mkdir past/skip &&
    touch_and_wait past/created &&
    touch past/skip/hidden &&
    touch_and_wait past/last &&
    printf "past/%s\n" skip created last >expect &&
    test_cmp expect actual
'

test_expect_success FANOTIFY 'recreated relative @<dir> stays unwatched with fanotify' '
    mkdir -p fan/skip fan/dot &&
    start_watch --fanotify --monitor --format %w%f fan @fan/skip @./fan/dot &&
    rmdir fan/skip fan/dot &&
    mkdir fan/skip fan/dot &&
    touch_and_wait "$PWD/fan/created" &&
    touch fan/skip/hidden fan/dot/hidden &&
    touch_and_wait "$PWD/fan/last" &&
    ! grep "/hidden$" actual
'

test_expect_success FANOTIFY 'relative @<dir> matches a full listed path with fanotify' '
    mkdir -p full/skip full/out/in &&
    start_watch --fanotify --monitor --format %w%f \
        "$PWD/full" "$PWD/full/out/in" @full/skip @./full/out/ &&
    touch full/skip/hidden full/out/hidden &&
    touch_and_wait "$PWD/full/out/in/seen" &&
    rm -r full/skip &&
    mkdir full/skip &&
    touch_and_wait "$PWD/full/created" &&
    touch full/skip/hidden &&
    mv full/skip full/keep &&
    touch_and_wait "$PWD/full/moved" &&
    touch_and_wait "$PWD/full/keep/seen" &&
    ! grep "/hidden$" actual
'

test_expect_success '@<dir> exclusions are read from --fromfile' '
    mkdir -p listed/keep listed/skip &&
    printf "listed\n@listed/skip\n" >watch-list &&
    start_watch --fromfile watch-list &&
    check_watched_dirs 2 &&
    touch listed/skip/hidden &&
    touch listed/keep/seen &&
    finish_watch 0 &&
    printf "listed/keep/ CREATE seen\n" >expect &&
    test_cmp expect actual
'

test_expect_success '--fromfile @<dir> with a trailing slash combines with command-line paths' '
    mkdir -p combined/keep combined/skip &&
    printf "@combined/skip/\n" >excludes &&
    start_watch --fromfile excludes combined &&
    check_watched_dirs 2 &&
    touch combined/skip/hidden &&
    touch combined/keep/seen &&
    finish_watch 0 &&
    printf "combined/keep/ CREATE seen\n" >expect &&
    test_cmp expect actual
'

test_done
