#!/bin/sh

test_description='events of a watched directory itself have its path'

. ./fanotify-common.sh
. ./watch-common.sh
. ./sharness.sh

if ! fanotify_supported; then
    skip_all="fanotify is not supported"
    test_done
fi

test_expect_success 'the path of a watched directory' '
    mkdir dir &&
    start_watcher fsnotifywait "Watches established." \
        --monitor --event ATTRIB --format "%w|%f" dir &&
    chmod 700 dir &&
    wait_for_line "$(realpath dir)/|" actual
'

test_expect_success 'the new path after a rename' '
    mkdir before &&
    start_watcher fsnotifywait "Watches established." \
        --monitor --event ATTRIB --format %w before &&
    chmod 700 before &&
    wait_for_line "$(realpath before)/" actual &&
    mv before after &&
    # A new directory with the old name is not watched.
    mkdir before &&
    chmod 755 after &&
    wait_for_line "$(realpath after)/" actual &&
    test "$(grep -cxF "$(realpath before)/" actual)" = 1
'

test_expect_success 'no lookup error for a subdirectory that is not watched' '
    mkdir -p parent/sub &&
    start_watcher fsnotifywait "Watches established." \
        --monitor --event ATTRIB --format %w parent &&
    chmod 700 parent/sub &&
    chmod 700 parent &&
    wait_for_line "$(realpath parent)/" actual &&
    ! grep "Failed" error
'

test_expect_success 'changes of a watched directory are counted' '
    mkdir counted &&
    start_watcher fsnotifywatch "Finished establishing watches, now collecting statistics." \
        --timeout 2 --event ATTRIB --event MOVE_SELF counted &&
    chmod 700 counted &&
    mv counted moved &&
    finish_watch 0 &&
    grep "^2 .* counted/$" actual &&
    # It is the only line of the table.
    tail -n 2 actual | grep "^total "
'

test_done
