# How the `write_*`/`sink_*` functions replace a file, or a partitioned directory, that already
# exists. Writing straight over it would lose the old contents whenever the write fails, and would
# truncate the input of a query that writes to a file it also reads: polars maps its input files into
# memory, so that means no rows at best, and a crash of the whole process at worst.

"""The file system path that polars writes to for `path`, or `nothing` if it isn't a local one."""
function _local_path(path::String)
    startswith(path, "file://") && return path[(ncodeunits("file://") + 1):end]
    occursin("://", path) && return nothing
    return startswith(path, "~/") ? expanduser(path) : path
end

"""
    _overwriting(write, path::String)

Runs `write(p)`, which must create the file `p`. `p` is `path` itself, unless `path` is an existing
file: `p` is then a new file next to it, moved over it once `write` has succeeded.
"""
function _overwriting(write::F, path::String) where {F}
    target = _local_path(path)
    # A device, a pipe or a read-only file is left to `write` (and its error messages).
    if target === nothing || !isfile(target) || !iswritable(target)
        write(path)
        return nothing
    end
    target = realpath(target) # replace what a symbolic link points to, not the link
    dir = iswritable(dirname(target)) ? dirname(target) : tempdir()
    new = tempname(dir; cleanup = false)
    try
        write(new)
        chmod(new, filemode(target) & 0o777)
        _move_over(new, target)
    finally
        rm(new; force = true)
    end
    return nothing
end

"""
    _overwriting_directory(write, path::String)

The same for a `write(p)` that adds files to the directory `p`: files of the same name are replaced
once `write` has succeeded, any others in `path` stay.
"""
function _overwriting_directory(write::F, path::String) where {F}
    target = _local_path(path)
    if target === nothing || !isdir(target) || isempty(readdir(target)) || !iswritable(target)
        write(path)
        return nothing
    end
    target = realpath(target)
    new = mktempdir(iswritable(dirname(target)) ? dirname(target) : tempdir(); cleanup = false)
    try
        write(new)
        for (dir, _, files) in walkdir(new), file in files
            to = normpath(target, relpath(dir, new), file)
            mkpath(dirname(to))
            _move_over(joinpath(dir, file), to)
        end
    finally
        rm(new; force = true, recursive = true)
    end
    return nothing
end

function _move_over(from::String, to::String)
    try
        Base.Filesystem.rename(from, to)
    catch e
        # Not possible between file systems, nor onto a mount point (as single files often are in
        # containers). `write` is done, so writing over the contents of `to` is safe by now.
        e isa Base.IOError || rethrow()
        open(input -> open(output -> write(output, input), to, "w"), from)
    end
    return nothing
end
