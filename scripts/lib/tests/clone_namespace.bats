#!/usr/bin/env bats
# Unit tests for scripts/lib/clone_namespace.sh: the namespace every resource
# a clone creates outside its own directory (clusters, containers, networks)
# is named from, so several clones can run on one machine at once.

load '../clone_namespace.sh'

setup() {
    unset CLONE_NAMESPACE
}

@test "a tracked clone directory is its own namespace" {
    run clone_namespace_resolve /home/u/dev/coffeeagntcy-892-suggested-prompt-e2e some-branch
    [ "$status" -eq 0 ]
    [ "$output" = "coffeeagntcy-892-suggested-prompt-e2e" ]
}

@test "a bare number-slug directory is a tracked clone too" {
    run clone_namespace_resolve /home/u/dev/892-prompts some-branch
    [ "$status" -eq 0 ]
    [ "$output" = "892-prompts" ]
}

@test "an untracked directory takes the branch name and a hash of it" {
    run clone_namespace_resolve /home/u/dev/coffeeagntcy feature/Login
    [ "$status" -eq 0 ]
    [[ "$output" =~ ^feature-login-[0-9a-f]{6}$ ]]
}

@test "the branch hash tells apart two branches that normalize alike" {
    a="$(clone_namespace_resolve /home/u/dev/repo feature/x)"
    b="$(clone_namespace_resolve /home/u/dev/repo feature-x)"
    [ "$a" != "$b" ]
}

@test "without a branch the directory name gets a hash of its path" {
    a="$(clone_namespace_resolve /home/u/one/repo '')"
    b="$(clone_namespace_resolve /home/u/two/repo '')"
    [[ "$a" =~ ^repo-[0-9a-f]{6}$ ]]
    [ "$a" != "$b" ]
}

@test "a directory name that needed changes keeps a hash of the original" {
    run clone_namespace_resolve /home/u/dev/Repo_Name-12-Fix.Thing b
    [ "$status" -eq 0 ]
    [[ "$output" =~ ^repo-name-12-fix-thing-[0-9a-f]{6}$ ]]
}

@test "CLONE_NAMESPACE overrides everything" {
    CLONE_NAMESPACE=my-ns run clone_namespace_resolve /home/u/dev/repo-1-x b
    [ "$status" -eq 0 ]
    [ "$output" = "my-ns" ]
}

@test "a malformed CLONE_NAMESPACE fails" {
    CLONE_NAMESPACE='Bad_Name' run clone_namespace_resolve /home/u/dev/repo-1-x b
    [ "$status" -eq 1 ]
    [[ "$output" == *"CLONE_NAMESPACE must match"* ]]
}

@test "a namespace longer than the maximum is cut and hashed" {
    run clone_namespace_fit coffeeagntcy-892-suggested-prompt-e2e 20
    [ "$status" -eq 0 ]
    [ "${#output}" -le 20 ]
    [[ "$output" =~ -[0-9a-f]{6}$ ]]
    other="$(clone_namespace_fit coffeeagntcy-892-suggested-prompt-e2f 20)"
    [ "$output" != "$other" ]
}

@test "a short namespace is left as it is" {
    run clone_namespace_fit short-ns 20
    [ "$output" = "short-ns" ]
}

@test "the command prints the namespace of the repository it runs in" {
    repo="$BATS_TEST_TMPDIR/demo-7-thing"
    mkdir -p "$repo"
    git -C "$repo" init -q
    run bash -c "cd '$repo' && source '$BATS_TEST_DIRNAME/../clone_namespace.sh' && clone_namespace"
    [ "$status" -eq 0 ]
    [ "$output" = "demo-7-thing" ]
}

@test "the command with --max cuts the namespace" {
    repo="$BATS_TEST_TMPDIR/demo-7-a-very-long-slug-indeed"
    mkdir -p "$repo"
    git -C "$repo" init -q
    run bash -c "cd '$repo' && source '$BATS_TEST_DIRNAME/../clone_namespace.sh' && clone_namespace --max 16"
    [ "$status" -eq 0 ]
    [ "${#output}" -le 16 ]
}
