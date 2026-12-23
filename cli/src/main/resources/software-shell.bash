if [[ -r ~/.bashrc ]]; then
    source ~/.bashrc
fi

if [[ $(type -t conda) != function ]]; then
    if ! truss_conda_base=$("${CONDA_EXE:-conda}" info --base) ||
        [[ ! -r $truss_conda_base/etc/profile.d/conda.sh ]] ||
        ! source "$truss_conda_base/etc/profile.d/conda.sh"; then
        printf 'truss: Could not initialize Conda. Make conda available on PATH or set CONDA_EXE.\n' >&2
        exit 1
    fi
    unset truss_conda_base
fi

if ! conda activate "$TRUSS_SOFTWARE_PREFIX"; then
    printf 'truss: Could not activate the Chipyard Conda environment at %s.\n' "$TRUSS_SOFTWARE_PREFIX" >&2
    exit 1
fi

export RISCV="$CONDA_PREFIX/riscv-tools"
if [[ $PATH != "$RISCV/bin" && $PATH != "$RISCV/bin:"* ]]; then
    export PATH="$RISCV/bin:$PATH"
fi

truss_firemarshal="${TRUSS_SOFTWARE_PREFIX%/*}/software/firemarshal"
unset TRUSS_SOFTWARE_PREFIX FIREMARSHAL_DIR MARSHAL_BOARD_DIR
if [[ -x $truss_firemarshal/marshal && -d $truss_firemarshal/boards/chipyard ]]; then
    export FIREMARSHAL_DIR="$truss_firemarshal"
    export MARSHAL_BOARD_DIR="$FIREMARSHAL_DIR/boards/chipyard"
    export PATH="$FIREMARSHAL_DIR:$PATH"
fi
unset truss_firemarshal
