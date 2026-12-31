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

test_expect_success 'a directory is not reported while it is renamed to @<dir>' '
    mkdir -p renamed/dir/sub &&
    start_watch --monitor --format %w%f renamed @renamed/skip &&
    mv renamed/dir renamed/skip &&
    touch_and_wait renamed/created &&
    touch renamed/skip/hidden renamed/skip/sub/hidden &&
    mkdir renamed/skip/new &&
    touch_and_wait renamed/ready &&
    mv renamed/skip renamed/dir && touch renamed/dir/first renamed/dir/new/first &&
    touch_and_wait renamed/dir/sub/last &&
    printf "renamed/%s\n" created ready dir/first dir/new/first dir/sub/last >expect &&
    test_cmp expect actual
'

test_expect_success 'late events from a directory that became @<dir> are only followed out of it' '
    mkdir -p late/dir/sub &&
    start_watch --monitor --format %w%f late @late/skip &&
    kill -STOP "$watcher" &&
    mv late/dir late/skip &&
    mkdir late/skip/new &&
    mv late/skip/sub late/back &&
    touch late/back/first &&
    mv late/back late/final &&
    kill -CONT "$watcher" &&
    touch_and_wait late/ready &&
    touch late/skip/new/hidden &&
    touch_and_wait late/final/last &&
    printf "late/%s\n" back/first ready final/last >expect &&
    test_cmp expect actual
'

test_expect_success '@<dir> applies to a directory whose parent is renamed' '
    mkdir -p parent/old/dir &&
    start_watch --monitor --format %w%f parent @parent/new/dir/ &&
    mv parent/old parent/new &&
    touch_and_wait parent/created &&
    touch parent/new/dir/hidden &&
    touch_and_wait parent/new/last &&
    printf "parent/%s\n" created new/last >expect &&
    test_cmp expect actual
'

test_expect_success 'a directory that is mistaken for @<dir> is still reported' '
    mkdir -p swapped/dir swapped/other outside/skip &&
    start_watch --monitor --format %f swapped @swapped/skip &&
    mv swapped/dir outside/dir &&
    mv outside/skip swapped/skip &&
    mv swapped/other outside/other &&
    mv outside/dir swapped/dir &&
    touch swapped/created && wait_for_line created actual &&
    touch swapped/dir/seen &&
    touch swapped/last && wait_for_line last actual &&
    printf "%s\n" created seen last >expect &&
    test_cmp expect actual
'

test_expect_success 'files are still reported after @<dir> is moved into a new directory' '
    mkdir -p out/dir/sub &&
    start_watch --monitor --format %f out @out/skip &&
    mv out/dir out/skip &&
    touch out/ready && wait_for_line ready actual &&
    kill -STOP "$watcher" &&
    mkdir out/new &&
    mv out/skip out/new/dir &&
    touch out/new/dir/sub/first out/new/dir/sub/second &&
    mv out/new out/final &&
    kill -CONT "$watcher" &&
    wait_for_line second actual &&
    grep -Fx first actual
'

test_expect_success 'files are still reported while @<dir> is outside for a moment' '
    mkdir -p moment/dir/sub &&
    start_watch --monitor --format %f moment @moment/skip &&
    mv moment/dir moment/skip &&
    touch moment/ready && wait_for_line ready actual &&
    kill -STOP "$watcher" &&
    mv moment/skip moved-out &&
    touch moved-out/sub/first moved-out/sub/second &&
    mv moved-out moment/skip &&
    kill -CONT "$watcher" &&
    wait_for_line second actual
'

test_expect_success 'files are still reported after @<dir> came back from outside' '
    mkdir -p back/dir/sub &&
    start_watch --monitor --format %f back @back/skip &&
    mv back/dir back/skip &&
    touch back/renamed && wait_for_line renamed actual &&
    mv back/skip came-back &&
    touch back/outside && wait_for_line outside actual &&
    mv came-back back/skip &&
    touch back/ready && wait_for_line ready actual &&
    sleep 1 &&
    kill -STOP "$watcher" &&
    mkdir back/new &&
    mv back/skip/sub back/new/sub &&
    touch back/new/sub/first &&
    mv back/new/sub back/skip/sub &&
    kill -CONT "$watcher" &&
    wait_for_line first actual
'

test_expect_success 'files are still reported after another directory replaced @<dir>' '
    mkdir -p staged/dir/sub &&
    start_watch --monitor --format %f staged @staged/skip &&
    mv staged/dir staged/skip &&
    touch staged/ready && wait_for_line ready actual &&
    kill -STOP "$watcher" &&
    mkdir -p staged/new/empty &&
    mv staged/skip staged/new/dir &&
    mv staged/new/empty staged/skip &&
    touch staged/new/dir/first staged/new/dir/sub/second &&
    rmdir staged/skip &&
    mv staged/new/dir staged/skip &&
    kill -CONT "$watcher" &&
    wait_for_line second actual &&
    grep -Fx first actual
'

mkdir ex1 ex2 && mv --exchange -T ex1 ex2 2>/dev/null && test_set_prereq EXCHANGE

test_expect_success EXCHANGE 'files are still reported after @<dir> was exchanged' '
    mkdir -p exch/dir/sub exch/skip/sub exch/new outside &&
    start_watch --monitor --format %f exch @exch/skip &&
    kill -STOP "$watcher" &&
    mv --exchange -T exch/dir exch/skip &&
    mv exch/skip outside/skip &&
    mv outside/skip exch/skip &&
    mkdir exch/made &&
    mv exch/skip/sub exch/made/sub &&
    touch exch/made/sub/x &&
    mv exch/made/sub exch/skip/sub &&
    mv exch/skip exch/new/skip &&
    kill -CONT "$watcher" &&
    touch exch/away && wait_for_line away actual &&
    mv exch/new/skip exch/skip &&
    touch exch/ready && wait_for_line ready actual &&
    sleep 1 &&
    kill -STOP "$watcher" &&
    mv exch/skip/sub exch/made/sub &&
    touch exch/made/sub/first &&
    mv exch/made/sub exch/skip/sub &&
    kill -CONT "$watcher" &&
    wait_for_line first actual
'

test_expect_success 'files are still reported while a listed directory is somewhere else' '
    mkdir -p top/dir &&
    start_watch --monitor --format %f top @top/skip &&
    mv top/dir top/skip &&
    touch top/ready && wait_for_line ready actual &&
    mv top top-moved &&
    touch top-moved/away && wait_for_line away actual &&
    sleep 1 &&
    kill -STOP "$watcher" &&
    touch top-moved/skip/first &&
    mv top-moved top &&
    kill -CONT "$watcher" &&
    wait_for_line first actual
'

test_expect_success 'files are still reported while a listed symlink is somewhere else' '
    mkdir -p real/dir links &&
    ln -s ../real links/dir &&
    start_watch --monitor --format %f links links/dir @links/dir/skip &&
    mv links/dir/dir links/dir/skip &&
    touch links/ready && wait_for_line ready actual &&
    sleep 1 &&
    kill -STOP "$watcher" &&
    mv links/dir links/moved &&
    touch links/moved/skip/first &&
    mv links/moved links/dir &&
    kill -CONT "$watcher" &&
    wait_for_line first actual
'

test_expect_success 'renames of a listed directory do not extend the timeout' '
    mkdir waiting &&
    start_watch --monitor waiting @waiting/skip &&
    {
        (
            for _ in $(seq 100); do
                mv waiting away && mv away waiting && sleep 0.05 || exit 1
            done
            touch finished
        ) &
    } &&
    renames=$! &&
    test_when_finished "kill $renames; wait $renames; :" &&
    finish_watch 2 &&
    kill -0 "$renames" &&
    test ! -e finished
'

test_expect_success 'files in a directory renamed to @<dir> do not extend the timeout' '
    mkdir -p silent/dir &&
    start_watch --monitor silent @silent/skip &&
    mv silent/dir silent/skip &&
    {
        (
            for i in $(seq 100); do
                touch "silent/skip/$i" && mkdir silent/skip/sub &&
                rmdir silent/skip/sub && sleep 0.05 || exit 1
            done
            touch written
        ) &
    } &&
    writes=$! &&
    test_when_finished "kill $writes; wait $writes; :" &&
    finish_watch 2 &&
    test_must_be_empty actual &&
    kill -0 "$writes" &&
    test ! -e written
'

test_expect_success 'a file created before the timeout is reported after hidden events' '
    mkdir -p queued/dir &&
    start_watch --monitor --format %f queued @queued/skip &&
    mv queued/dir queued/skip &&
    kill -STOP "$watcher" &&
    touch queued/skip/hidden &&
    mv queued queued-moved && mv queued-moved queued &&
    touch queued/seen &&
    sleep 2 &&
    kill -CONT "$watcher" &&
    finish_watch 2 &&
    echo seen >expect &&
    test_cmp expect actual
'

test_expect_success 'files are still reported if a filter hides that @<dir> was renamed' '
    mkdir -p filtered/dir/sub &&
    start_watch --monitor --exclude "sub/?$" --format %f filtered @filtered/skip &&
    mv filtered/dir filtered/skip &&
    touch filtered/ready && wait_for_line ready actual &&
    kill -STOP "$watcher" &&
    mv filtered/skip/sub filtered/seen &&
    touch filtered/seen/first &&
    mv filtered/seen filtered/skip/sub &&
    kill -CONT "$watcher" &&
    wait_for_line first actual
'

test_expect_success '@<dir> applies again after several quick renames' '
    mkdir -p quick/dir quick/one &&
    start_watch --monitor --format %f quick @quick/skip &&
    kill -STOP "$watcher" &&
    mv quick/dir quick/skip &&
    mv quick/one quick/two &&
    mv quick/two quick/one &&
    kill -CONT "$watcher" &&
    touch quick/ready && wait_for_line ready actual &&
    sleep 1 &&
    touch quick/skip/hidden &&
    touch quick/last && wait_for_line last actual &&
    ! grep hidden actual
'

test_expect_success 'the target of a symlink in @<dir> is still reported' '
    mkdir -p linked/dir target &&
    ln -s ../../target linked/dir/link &&
    start_watch --monitor --format %f linked linked/dir/link target @linked/skip &&
    mv linked/dir linked/skip &&
    mkdir target/new && wait_for_line new actual &&
    touch linked/ready && wait_for_line ready actual &&
    touch target/new/seen && wait_for_line seen actual
'

test_expect_success 'two renames in a row replace @<dir> below a listed symlink' '
    mkdir -p releases/old releases/tmp/sub &&
    ln -s releases current &&
    start_watch --monitor --format %w%f current @current/build &&
    mv current/old current/build &&
    touch_and_wait current/ready &&
    kill -STOP "$watcher" &&
    mv current/build current/prev &&
    mv current/tmp current/build &&
    touch current/build/sub/hidden current/prev/seen &&
    kill -CONT "$watcher" &&
    wait_for_line current/prev/seen actual &&
    printf "current/%s\n" ready prev/seen >expect &&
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

test_expect_success EXCHANGE 'all of @<dir> is reported after it was exchanged' '
    mkdir -p switched/skip/keep switched/live/keep &&
    start_watch --monitor --format %w%f switched @switched/skip switched/skip/keep &&
    mv --exchange -T switched/live switched/skip &&
    touch_and_wait switched/exchanged &&
    touch_and_wait switched/live/first &&
    touch_and_wait switched/skip/keep/last
'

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

test_expect_success 'a listed path is watched again if only it is recreated' '
    mkdir -p only/skip/keep only/skip/sub/keep only/skip/all/keep &&
    touch only/skip/file &&
    start_watch --monitor --event CREATE,CLOSE_WRITE --format "%e %w%f" only @only/skip \
        only/skip/keep "$PWD/only/skip/sub/keep" ./only/skip/all ./only/skip/all/keep \
        ./only/skip/file &&
    touch only/skip/all/1 && wait_for_line "CREATE ./only/skip/all/1" actual &&
    wait_for_line "CLOSE_WRITE,CLOSE ./only/skip/all/1" actual &&
    rm -r only/skip/keep only/skip/sub only/skip/all &&
    mkdir only/skip/keep only/skip/sub only/skip/all only/skip/hidden &&
    touch only/created && wait_for_line "CREATE only/created" actual &&
    mkdir only/skip/sub/keep only/skip/all/keep &&
    touch only/again && wait_for_line "CREATE only/again" actual &&
    touch only/skip/hidden/hidden only/skip/sub/hidden &&
    touch only/skip/keep/2 && wait_for_line "CREATE only/skip/keep/2" actual &&
    touch only/skip/sub/keep/3 && wait_for_line "CREATE $PWD/only/skip/sub/keep/3" actual &&
    touch only/skip/all/keep/4 && wait_for_line "CREATE ./only/skip/all/keep/4" actual &&
    touch only/skip/all/5 && wait_for_line "CREATE ./only/skip/all/5" actual &&
    echo >only/new && mv only/new only/skip/file &&
    touch only/saved && wait_for_line "CREATE only/saved" actual &&
    echo >only/skip/file && wait_for_line "CLOSE_WRITE,CLOSE ./only/skip/file" actual &&
    grep "CREATE,ISDIR only/skip/keep$" actual &&
    grep "CREATE,ISDIR only/skip/all$" actual &&
    ! grep -e hidden -e "skip/sub$" actual &&
    ! grep "watch only" error
'

test_expect_success 'recreating a listed path does not extend the timeout if nothing is reported' '
    mkdir -p unseen/skip/sub/keep &&
    start_watcher inotifywait "Watches established." --inotify --timeout 2 --event MODIFY \
        --recursive --monitor unseen @unseen/skip unseen/skip/sub/keep &&
    {
        (
            for _ in $(seq 100); do
                rm -r unseen/skip/sub && mkdir -p unseen/skip/sub/keep && sleep 0.05 || exit 1
            done
            touch recreated
        ) &
    } &&
    writes=$! &&
    test_when_finished "kill $writes; wait $writes; :" &&
    finish_watch 2 &&
    test_must_be_empty actual &&
    kill -0 "$writes" &&
    test ! -e recreated
'

test_expect_success 'a listed path is watched again after another one took its place' '
    mkdir -p placed/skip/keep placed/dir incoming/placed incoming/next incoming/more/keep away &&
    start_watch --monitor --format %w%f placed @placed/skip placed/skip/keep &&
    mv placed/skip/keep placed/skip/old &&
    touch_and_wait placed/moved &&
    # A listed directory keeps its name if it is renamed in there.
    touch placed/skip/old/1 && wait_for_line placed/skip/keep/1 actual &&
    mv placed/skip/old placed/skip/keep &&
    touch_and_wait placed/skip/keep/2 &&
    mv placed/skip/keep placed/skip/old &&
    mv incoming/placed placed/skip/keep &&
    touch_and_wait placed/replaced &&
    touch_and_wait placed/skip/keep/3 &&
    mv placed/skip/keep placed/skip/old &&
    touch_and_wait placed/ready &&
    mv placed/dir away/placed && mv incoming/next placed/skip/keep &&
    touch_and_wait placed/again &&
    touch away/placed/wrong &&
    touch_and_wait placed/skip/keep/last &&
    ! grep wrong actual &&
    mv placed/skip away/gone && mv incoming/more placed/more &&
    touch_and_wait placed/gone &&
    touch away/gone/keep/old &&
    touch_and_wait placed/more/keep/new &&
    ! grep "more/.*old" actual
'

test_expect_success 'a listed path is watched after the directory above it is replaced' '
    mkdir -p above/skip/sub/keep above/stage/keep away/above &&
    start_watch --monitor --format %w%f above @above/skip above/skip/sub/keep &&
    mv above/skip/sub away/above &&
    mv above/stage above/skip/sub &&
    touch_and_wait above/replaced &&
    touch above/skip/sub/hidden &&
    touch_and_wait above/skip/sub/keep/last &&
    ! grep hidden actual
'

test_expect_success 'all of @<dir> is reported after it was renamed, and the listed path when it is back' '
    mkdir -p named/skip/keep named/skip/other incoming/named/keep &&
    start_watch --monitor --include "[.]txt$" --format %w%f named @named/skip named/skip/keep &&
    mv named/skip named/new &&
    touch_and_wait named/renamed.txt &&
    touch_and_wait named/new/first.txt &&
    touch_and_wait named/new/other/second.txt &&
    mv incoming/named named/skip &&
    touch_and_wait named/back.txt &&
    rmdir named/skip/keep && mkdir named/skip/keep &&
    touch_and_wait named/again.txt &&
    touch_and_wait named/skip/keep/last.txt
'

test_expect_success 'events are reported if their directory was moved to a new @<dir> right after' '
    mkdir -p late/skip/keep late/dir &&
    start_watch --monitor --format %f late @late/skip late/skip/keep &&
    kill -STOP $watcher &&
    test_when_finished "kill -CONT $watcher" &&
    rm -r late/skip &&
    mkdir -p late/skip/keep &&
    touch late/dir/seen &&
    mv late/dir late/skip/dir &&
    kill -CONT $watcher &&
    wait_for_line seen actual
'

test_expect_success FANOTIFY 'only the listed path is watched again with fanotify' '
    mkdir -p fan-only/skip/sub/keep away/fan-only &&
    ln -s fan-only fan-link &&
    start_watch --fanotify --monitor --format %w%f \
        fan-link/ @fan-link/skip fan-link/skip/sub/keep &&
    rm -r fan-only/skip/sub &&
    mkdir fan-only/skip/sub fan-only/skip/hidden &&
    touch_and_wait "$PWD/fan-only/created" &&
    mkdir fan-only/skip/sub/keep &&
    touch_and_wait "$PWD/fan-only/again" &&
    touch_and_wait "$PWD/fan-only/skip/sub/keep/seen" &&
    mv fan-only/skip fan-only/new &&
    touch_and_wait "$PWD/fan-only/renamed" &&
    touch_and_wait "$PWD/fan-only/new/last" &&
    ! grep /hidden actual error &&
    ! grep "skip/sub$" actual &&
    mv fan-only/new away/fan-only &&
    touch_and_wait "$PWD/fan-only/moved" &&
    ! grep "Error" error
'

test_expect_success 'a replaced path is only reported where it is listed' '
    mkdir -p place/skip/live/keep place/skip/last/keep2 &&
    start_watch --monitor --event CREATE --format %w%f place @place/skip \
        place/skip/live/keep place/skip/last/keep2 &&
    mv place/skip/live place/skip/old &&
    rmdir place/skip/old/keep && mkdir place/skip/old/keep &&
    touch_and_wait place/first &&
    ! grep keep actual &&
    rm -r place/skip/last && mv place/skip/old place/skip/last &&
    touch_and_wait place/second &&
    mkdir place/skip/last/keep2 &&
    touch_and_wait place/third &&
    touch_and_wait place/skip/last/keep2/seen &&
    mkdir -p place/skip/live/keep &&
    touch_and_wait place/fourth &&
    touch_and_wait place/skip/live/keep/seen
'

test_expect_success FANOTIFY 'a replaced path is only reported where it is listed with fanotify' '
    mkdir -p fan-place/skip/live/keep &&
    start_watch --fanotify --monitor --format %w%f \
        fan-place @fan-place/skip fan-place/skip/live/keep &&
    mv fan-place/skip/live fan-place/skip/old &&
    rmdir fan-place/skip/old/keep && mkdir fan-place/skip/old/keep &&
    touch_and_wait "$PWD/fan-place/replaced" &&
    mkdir -p fan-place/skip/live/keep &&
    touch_and_wait "$PWD/fan-place/back" &&
    touch_and_wait "$PWD/fan-place/skip/live/keep/seen" &&
    ! grep "/old/keep$" actual
'

test_expect_success FANOTIFY '@<dir> in a listed path stays unwatched with fanotify when that is replaced' '
    mkdir -p fan-in/skip/keep/skip/keep incoming/fan-in/skip/keep &&
    start_watch --fanotify --monitor --format %w%f fan-in @fan-in/skip \
        fan-in/skip/keep @fan-in/skip/keep/skip fan-in/skip/keep/skip/keep &&
    rm -r fan-in/skip/keep &&
    mv incoming/fan-in fan-in/skip/keep &&
    touch_and_wait "$PWD/fan-in/replaced" &&
    touch fan-in/skip/keep/skip/hidden &&
    touch_and_wait "$PWD/fan-in/skip/keep/seen" &&
    touch_and_wait "$PWD/fan-in/skip/keep/skip/keep/last" &&
    ! grep "/hidden$" actual
'

test_expect_success 'a directory moved to a listed path is watched completely' '
    mkdir -p onto/skip/keep onto/new/sub &&
    start_watch --monitor --format %w%f onto @onto/skip onto/skip/keep @onto/new/sub &&
    rmdir onto/skip/keep &&
    touch_and_wait onto/removed &&
    mv onto/new onto/skip/keep &&
    touch_and_wait onto/moved &&
    touch_and_wait onto/skip/keep/sub/seen
'

test_expect_success FANOTIFY 'no event of a listed file is lost with fanotify after @<dir> is recreated' '
    mkdir -p fan-new/skip && touch fan-new/skip/file &&
    start_watch --fanotify --monitor --format "%e %w%f" --event close_write --event delete \
        fan-new @fan-new/skip fan-new/skip/file &&
    rm -r fan-new/skip && mkdir fan-new/skip &&
    touch fan-new/created && wait_for_line "CREATE $PWD/fan-new/created" actual &&
    touch fan-new/skip/file && rm fan-new/skip/file &&
    wait_for_line "DELETE $PWD/fan-new/skip/file" actual &&
    grep "CLOSE_WRITE.* $PWD/fan-new/skip/file$" actual
'

test_expect_success FANOTIFY 'a listed path is watched again with fanotify right after another move' '
    mkdir -p fan-two/skip/keep fan-two/dir incoming/fan-two away &&
    start_watch --fanotify --monitor --format %w%f \
        "$PWD/fan-two" "@$PWD/fan-two/skip" "$PWD/fan-two/skip/keep" &&
    rmdir fan-two/skip/keep &&
    touch_and_wait "$PWD/fan-two/removed" &&
    mv fan-two/dir away/fan-two && mv incoming/fan-two fan-two/skip/keep &&
    touch_and_wait "$PWD/fan-two/moved" &&
    touch_and_wait "$PWD/fan-two/skip/keep/seen"
'

test_expect_success FANOTIFY,PROC_FDINFO 'replacing listed paths often with fanotify opens few files' '
    mkdir -p fan-often/skip/keep && touch fan-often/skip/file fan-often/skip/keep/file &&
    start_watch --fanotify --monitor --format %w%f \
        fan-often @fan-often/skip fan-often/skip/file \
        fan-often/skip/keep fan-often/skip/keep/file &&
    touch_and_wait "$PWD/fan-often/before" &&
    files=$(ls /proc/$watcher/fd | wc -l) &&
    for i in 1 2 3 4 5; do
        touch fan-often/new && mv fan-often/new fan-often/skip/file || return 1
    done &&
    touch_and_wait "$PWD/fan-often/after" &&
    test $(ls /proc/$watcher/fd | wc -l) -eq $files &&
    for i in 1 2 3; do
        rm -r fan-often/skip/keep && mkdir fan-often/skip/keep &&
        touch fan-often/skip/keep/file && touch_and_wait "$PWD/fan-often/again-$i" || return 1
    done &&
    # Those of the deleted directories are closed after the last event.
    for i in $(seq 20); do
        test $(ls /proc/$watcher/fd | wc -l) -eq $files && return 0
        sleep 0.05
    done &&
    return 1
'

test_expect_success FANOTIFY 'a big listed directory is replaced within the open-file limit with fanotify' '
    for i in $(test_seq 1 40); do
        mkdir -p fan-big/skip/keep/$i incoming/fan-big/$i || return 1
    done &&
    limit=$(ulimit -n) && ulimit -S -n 64 &&
    start_watch --fanotify --monitor --format %w%f fan-big @fan-big/skip fan-big/skip/keep &&
    ulimit -S -n $limit &&
    kill -STOP $watcher &&
    touch fan-big/skip/keep/1/last &&
    rm -r fan-big/skip/keep && mv incoming/fan-big fan-big/skip/keep &&
    mkdir fan-big/other &&
    kill -CONT $watcher &&
    touch_and_wait "$PWD/fan-big/moved" &&
    grep "^$PWD/fan-big/skip/keep/1.*/last$" actual &&
    for i in other skip/keep $(test_seq 1 40 | sed s,^,skip/keep/,); do
        touch_and_wait "$PWD/fan-big/$i/seen" || return 1
    done
'

test_expect_success FANOTIFY,PROC_FDINFO 'the open-file limit hides no listed path with fanotify and shows no other one' '
    mkdir -p fan-full/skip/keep/out/in &&
    set -- fan-full @fan-full/skip fan-full/skip/keep \
        @fan-full/skip/keep/out fan-full/skip/keep/out/in &&
    start_watch --fanotify --monitor --format %w%f "$@" &&
    files=$(ls /proc/$watcher/fd | wc -l) && kill $watcher &&
    limit=$(ulimit -n) &&
    for less in 0 1 2; do
        ulimit -S -n $((files - less)) &&
        start_watch --fanotify --monitor --format %w%f "$@" &&
        ulimit -S -n $limit &&
        touch fan-full/skip/hidden$less fan-full/skip/keep/out/hidden$less &&
        touch_and_wait "$PWD/fan-full/skip/keep/$less" &&
        touch_and_wait "$PWD/fan-full/skip/keep/out/in/$less" &&
        ! grep hidden actual error && kill $watcher || return 1
    done
'

test_expect_success FANOTIFY 'events of a deleted directory keep their path with fanotify' '
    mkdir -p fan-late/skip/keep fan-late/dir &&
    start_watch --fanotify --monitor --format %w%f \
        fan-late @fan-late/skip fan-late/skip/keep &&
    kill -STOP $watcher &&
    rmdir fan-late/skip/keep && mkdir fan-late/skip/keep &&
    touch fan-late/dir/last && rm -r fan-late/dir &&
    kill -CONT $watcher &&
    touch_and_wait "$PWD/fan-late/after" &&
    grep "^$PWD/fan-late/dir.*/last$" actual
'

test_expect_success FANOTIFY 'a listed file keeps its path with fanotify after its directory is gone' '
    mkdir -p fan-open/skip/keep fan-open/dir && touch fan-open/dir/log &&
    start_watch --fanotify --monitor --format %w%f --event create --event modify \
        fan-open @fan-open/skip fan-open/skip/keep fan-open/dir/log &&
    exec 5>>fan-open/dir/log &&
    test_when_finished "exec 5>&-" &&
    rm -r fan-open/dir &&
    for new in 1 2; do
        mkdir fan-open/$new && wait_for_line "$PWD/fan-open/$new" actual || return 1
    done &&
    echo text >&5 &&
    wait_for_line "$PWD/fan-open/dir (deleted)/log" actual
'

test_expect_success FANOTIFY 'a listed file is reported with fanotify under the new name of @<dir>' '
    for include in . /new; do
        rm -rf fan-warm && mkdir -p fan-warm/skip && touch fan-warm/skip/file &&
        start_watch --fanotify --monitor --include $include --format %w%f --event modify \
            "$PWD/fan-warm" "@$PWD/fan-warm/skip" "$PWD/fan-warm/skip/file" &&
        echo text >fan-warm/skip/file &&
        touch_and_wait "$PWD/fan-warm/new-file" &&
        mv fan-warm/skip fan-warm/new &&
        echo text >fan-warm/new/file &&
        wait_for_line "$PWD/fan-warm/new/file" actual &&
        mv fan-warm/new fan-warm/newer &&
        echo text >fan-warm/newer/file &&
        wait_for_line "$PWD/fan-warm/newer/file" actual &&
        kill $watcher || return 1
    done
'

test_expect_success FANOTIFY 'events from before a rename keep the old path with fanotify' '
    mkdir -p fan-queue/skip/keep fan-queue/dir && touch fan-queue/dir/first &&
    start_watch --fanotify --monitor --include "/dir/|/last" --format %w%f --event modify \
        fan-queue @fan-queue/skip fan-queue/skip/keep &&
    echo 1 >>fan-queue/dir/first && wait_for_line "$PWD/fan-queue/dir/first" actual &&
    kill -STOP $watcher &&
    echo 2 >>fan-queue/dir/first && mv fan-queue/dir fan-queue/new &&
    echo 3 >fan-queue/last &&
    kill -CONT $watcher &&
    wait_for_line "$PWD/fan-queue/last" actual &&
    test "$(grep -c "/dir/first$" actual)" = 2
'

test_expect_success FANOTIFY 'other directories can be renamed twice with fanotify' '
    mkdir -p fan-twice/skip/keep fan-twice/dir &&
    start_watch --fanotify --monitor --format %w%f --event modify \
        fan-twice @fan-twice/skip fan-twice/skip/keep &&
    mv fan-twice/dir fan-twice/stage && touch_and_wait "$PWD/fan-twice/1" &&
    echo 1 >fan-twice/stage/file &&
    wait_for_line "$PWD/fan-twice/stage/file" actual &&
    mv fan-twice/stage fan-twice/final && touch_and_wait "$PWD/fan-twice/2" &&
    echo 2 >>fan-twice/final/file &&
    wait_for_line "$PWD/fan-twice/final/file" actual
'

test_expect_success FANOTIFY 'all of @<dir> is reported with fanotify after it got a used name' '
    mkdir -p fan-used/skip/keep fan-used/new &&
    start_watch --fanotify --monitor --format %w%f \
        "$PWD/fan-used" "@$PWD/fan-used/skip" "$PWD/fan-used/skip/keep" &&
    rmdir fan-used/new && mv fan-used/skip fan-used/new &&
    touch_and_wait "$PWD/fan-used/renamed" &&
    touch_and_wait "$PWD/fan-used/new/last"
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
