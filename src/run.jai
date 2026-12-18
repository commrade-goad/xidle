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

child_start :: (child: *Child) -> bool {
    xlog("run: %", child.command);
    if !create_process(*child.process, "/bin/sh", "-c", child.command, kill_process_if_parent_exits = false) {
        xwarn("cannot run: %", child.command);
        return false;
    }
    array_add(*children, child);
    return true;
}

queue_next :: () {
    while opt_wait && children.count == 0 && queue.count > 0 {
        child := queue[0];
        array_ordered_remove_by_index(*queue, 0);
        if !child_start(child) child_finished(child);
    }
}

run_commands :: (commands: [] string, done: Batch_Done = null) {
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
        if opt_wait array_add(*queue, child);
        else if !child_start(child) child_finished(child);
    }
    queue_next();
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
    queue_next();
}
