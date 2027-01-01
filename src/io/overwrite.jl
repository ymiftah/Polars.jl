# How the `write_*`/`sink_*` functions put their files in place. A write that fails leaves everything
# as it was: neither part of a new file, nor an old one that is gone. Writing straight over an old file
# would also truncate the input of a query that writes to a file it reads: polars maps its input files
# into memory, so that means no rows at best, and a crash of the whole process at worst.

"""The file system path that polars writes to for `path`, or `nothing` if it isn't a local one."""
function _local_path(path::String)
    if startswith(path, "file://")
        path = chopprefix(path, "file://")
        # In "file:///C:/data", the path starts after the slash.
        return String(Sys.iswindows() && occursin(r"^/[A-Za-z]:", path) ? path[2:end] : path)
    end
    occursin("://", path) && return nothing
    return path
end

"""
What polars gets to write to `path`, whose `_local_path` is `target`: for a "file:///" URI, the path. Given the
URI, polars 0.55 writes as it does to cloud storage: to a new file that is then moved to the path, and so in
place of a link, a pipe or a device that is there. Nor does it use the files of `io/sink_file.rs` then.

A URI that names a host is left to polars.
"""
_path_for_polars(path::String, target) = target !== nothing && startswith(path, "file:///") ? target : path

"""Whether something is at `path`. On Windows, `ispath(path)` doesn't look where a link points to."""
_exists(path::String) = ispath(stat(path))

"""
    _overwriting(write, path::AbstractString)

Runs `write(p)`, which must create the file `p`. `p` is `path` itself, unless `path` is an existing
file: `p` is then a new file next to it, moved over it once `write` has succeeded. Either way, what a
failed `write` has created is removed.
"""
function _overwriting(write::F, path::AbstractString) where {F}
    path = _path(path)
    target = _local_path(path)
    path = _path_for_polars(path, target)
    if target !== nothing && !_exists(target)
        dangling = islink(target) # the new file is where the link points to
        try
            write(path)
        catch
            dangling || _remove(target)
            dangling && _exists(target) && _remove(realpath(target))
            rethrow()
        end
        return nothing
    end
    # A device, a pipe or a read-only file is left to `write` (and its error messages).
    if target === nothing || !isfile(target) || !iswritable(target)
        write(path)
        return nothing
    end
    target = realpath(target) # replace what a symbolic link points to, not the link
    dir = iswritable(dirname(target)) ? dirname(target) : tempdir()
    new = tempname(dir) # which Julia removes at its end, if Ctrl-C ends the script here
    try
        write(new)
        try
            chmod(new, filemode(target) & 0o777)
        catch err
            err isa Base.IOError || rethrow() # some file systems have no permissions to set
        end
        _move_over(new, target)
    finally
        _remove(new)
    end
    return nothing
end

"""
    _overwriting_directory(write, path::AbstractString)

The same for a `write(p)` that adds files to the directory `p`: they are moved to `path` once `write`
has succeeded, over those of the same name. Any others in `path` stay.
"""
function _overwriting_directory(write::F, path::AbstractString) where {F}
    path = _path(path)
    target = _local_path(path)
    if target !== nothing
        path = _path_for_polars(path, target)
        target = _exists(target) ? realpath(target) : abspath(target)
    end
    parent = target === nothing ? "" : _existing_parent(target)
    # What can't become a directory to write to is left to `write` (and its error messages).
    if target === nothing || !isdir(parent) || (_exists(target) && !(isdir(target) && iswritable(target)))
        write(path)
        return nothing
    end
    new = mktempdir(iswritable(parent) ? parent : tempdir())
    try
        write(new)
        for (dir, _, files) in walkdir(new), file in files
            to = normpath(target, relpath(dir, new), file)
            mkpath(dirname(to))
            _move_over(joinpath(dir, file), to)
        end
    finally
        _remove(new; recursive = true)
    end
    return nothing
end

"""The closest of the directories that `path` is in that there is."""
function _existing_parent(path::AbstractString)
    parent = dirname(path)
    while !_exists(parent) && dirname(parent) != parent
        parent = dirname(parent)
    end
    return parent
end

"""Removes `path`, if it is there. Failing to do so mustn't hide why the file couldn't be written."""
function _remove(path::String; recursive::Bool = false)
    try
        rm(path; force = true, recursive)
    catch e
        e isa Base.IOError || rethrow()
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
