Batch_Done :: #type ();

Batch :: struct {
    remaining: int;
    done: Batch_Done;
}

Child :: struct {
    process: Process;
    command: string;
    batch: *Batch;
}

children: [..] *Child; // running
queue: [..] *Child;    // waiting for their turn (--wait)
sleep_children: [..] *Child; // running before-sleep commands
sleep_queue: [..] *Child;    // before-sleep commands waiting for their turn

child_finished :: (child: *Child) {
    batch := child.batch;
    free(child);
    if !batch return;
    batch.remaining -= 1;
    if batch.remaining <= 0 {
        if batch.done batch.done();
        free(batch);
    }
}

child_start :: (child: *Child, for_sleep: bool = false) -> bool {
    xlog("run: %", child.command);
    if !create_process(*child.process, "/bin/sh", "-c", child.command, kill_process_if_parent_exits = false) {
        xwarn("cannot run: %", child.command);
        return false;
    }
    if for_sleep array_add(*sleep_children, child);
    else array_add(*children, child);
    return true;
}

queue_next :: (for_sleep: bool = false) {
    if for_sleep {
        while opt_wait && sleep_children.count == 0 && sleep_queue.count > 0 {
            child := sleep_queue[0];
            array_ordered_remove_by_index(*sleep_queue, 0);
            if !child_start(child, true) child_finished(child);
        }
    } else {
        while opt_wait && children.count == 0 && queue.count > 0 {
            child := queue[0];
            array_ordered_remove_by_index(*queue, 0);
            if !child_start(child) child_finished(child);
        }
    }
}

run_commands :: (commands: [] string, done: Batch_Done = null, for_sleep: bool = false) {
    if commands.count == 0 {
        if done done();
        return;
    }
    batch: *Batch;
    if opt_wait && done {
        batch = New(Batch);
        batch.remaining = commands.count;
        batch.done = done;
    }
    for commands {
        child := New(Child);
        child.command = copy_string(it);
        child.batch = batch;
        if opt_wait {
            if for_sleep array_add(*sleep_queue, child);
            else array_add(*queue, child);
        } else if !child_start(child, for_sleep) child_finished(child);
    }
    queue_next(for_sleep);
    if !opt_wait && done done();
}

children_pump :: () {
    for < children {
        ok, result := get_process_result(*it.process, 0);
        if ok && result.type == .STILL_RUNNING continue;
        deinit(*it.process);
        xlog("done: % (%)", it.command, ifx ok then result.exit_code else -1);
        child := it;
        remove it;
        child_finished(child);
    }
    for < sleep_children {
        ok, result := get_process_result(*it.process, 0);
        if ok && result.type == .STILL_RUNNING continue;
        deinit(*it.process);
        xlog("done: % (%)", it.command, ifx ok then result.exit_code else -1);
        child := it;
        remove it;
        child_finished(child);
    }
    queue_next();
    queue_next(true);
}
