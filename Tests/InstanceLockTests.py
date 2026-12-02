"""Exercise the real OS lock with concurrent, separate processes."""
import pathlib
import select
import subprocess
import tempfile

PROBE = pathlib.Path(__file__).resolve().parents[1] / 'build/tests/instance-lock-probe'
children = []


def line(process):
    readable, _, _ = select.select([process.stdout], [], [], 10)
    assert readable, 'Instance lock probe timed out'
    value = process.stdout.readline().strip()
    assert value, 'Probe exited without a result'
    return value


def spawn(path):
    process = subprocess.Popen([str(PROBE), str(path)], stdin=subprocess.PIPE,
                               stdout=subprocess.PIPE, text=True, bufsize=1)
    children.append(process)
    assert line(process) == 'ready'
    return process


def go(process):
    process.stdin.write('go\n')
    process.stdin.flush()


def acquire(path):
    process = spawn(path)
    go(process)
    assert line(process) == f'owned {process.pid}'
    return process


try:
    with tempfile.TemporaryDirectory(prefix='qscreen-instance-tests-') as directory:
        folder = pathlib.Path(directory)
        path = folder / 'instance.lock'
        # The PID alone is never treated as a lock; stale or corrupt metadata is safe.
        path.write_text('999999999\n')
        owner = acquire(path)
        duplicate = spawn(path)
        go(duplicate)
        assert line(duplicate) == f'busy {owner.pid}'
        assert duplicate.wait(timeout=5) == 0
        owner.stdin.write('release\n')
        owner.stdin.flush()
        assert owner.wait(timeout=5) == 0
        owner = acquire(path)
        owner.kill()
        owner.wait(timeout=5)
        # SIGKILL releases ownership even though the lock file and PID remain.
        owner = acquire(path)
        owner.stdin.close()
        assert owner.wait(timeout=5) == 0
        for _ in range(3):
            contenders = [spawn(path) for _ in range(8)]
            for contender in contenders:
                go(contender)
            results = [(contender, line(contender)) for contender in contenders]
            winners = [contender for contender, result in results if result == f'owned {contender.pid}']
            assert len(winners) == 1, results
            winner = winners[0]
            for contender, result in results:
                if contender is winner:
                    continue
                # Another process can see the lock before its owner has finished
                # writing the PID. The launch coordinator retries this state.
                assert result in ('busy 0', f'busy {winner.pid}'), results
                assert contender.wait(timeout=5) == 0
            follower = spawn(path)
            go(follower)
            assert line(follower) == f'busy {winner.pid}'
            assert follower.wait(timeout=5) == 0
            winner.stdin.close()
            assert winner.wait(timeout=5) == 0
        victim = folder / 'untouched.txt'
        victim.write_text('keep me')
        link = folder / 'symlink.lock'
        link.symlink_to(victim)
        blocked = spawn(link)
        go(blocked)
        assert line(blocked) == 'error'
        assert blocked.wait(timeout=5) == 1
        assert victim.read_text() == 'keep me'
    print('Passed: concurrent launch races, owner handoff PID, relaunch after quit, crash recovery, stale metadata and symlink refusal.')
finally:
    for process in children:
        if process.poll() is None:
            process.kill()
        process.wait(timeout=5)
