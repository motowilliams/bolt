# Golang Starter Package for Bolt

Go application development tasks for building, testing, and formatting Go code.

## Included Tasks

- **`format`** (alias: `fmt`) - Formats Go files using `go fmt`
- **`lint`** - Validates Go code using `go vet`
- **`test`** - Runs Go tests using `go test`
- **`build`** - Builds Go application (depends on format, lint, test)

## Requirements

**Option 1: Local Go Installation**
- Go 1.21+ CLI: https://go.dev/doc/install
  - **Windows**: `winget install GoLang.Go`
  - **Linux**: Download from https://go.dev/dl/
  - **macOS**: `brew install go`

**Option 2: Docker (Automatic Fallback)**
- Docker Engine: https://docs.docker.com/get-docker/
- Tasks automatically use `golang:1.22-alpine` image when Go is not installed

- PowerShell 7.0+

## Installation

### Option 1: Download from GitHub Releases (Recommended)

```powershell
# Interactive script to download and install starter packages
irm https://raw.githubusercontent.com/motowilliams/bolt/main/Download-Starter.ps1 | iex
```

### Option 2: Manual Copy from Source

**Single Package (Standard):**
```powershell
# From your project root
Copy-Item -Path "packages/.build-golang/Invoke-*.ps1" -Destination ".build/" -Force
```

**Multi-Package (Namespaced) - New in Bolt v0.6.0:**
```powershell
# Create namespace subdirectory
New-Item -ItemType Directory -Path ".build/golang" -Force

# Copy tasks to namespace subdirectory
Copy-Item -Path "packages/.build-golang/Invoke-*.ps1" -Destination ".build/golang/" -Force
```

With namespaced installation, tasks are prefixed: `golang-format`, `golang-lint`, `golang-test`, `golang-build`. This allows using multiple package starters (e.g., Bicep + Golang) without conflicts.

## Configuration

### Custom Go Project Directory

Configure the path to your Go files using `bolt.settings.json`:

```json
{
  "GoPath": "src/"
}
```

Or for a different project structure:

```json
{
  "GoPath": "cmd/myapp/"
}
```

Tasks now require explicit configuration - no default fallback paths.

### Custom Tool Path

If Go CLI is installed in a non-standard location, configure the executable path:

```json
{
  "GoToolPath": "/usr/local/go/bin/go",
  "GoPath": "src/"
}
```

**Windows example:**
```json
{
  "GoToolPath": "C:\\Go\\bin\\go.exe",
  "GoPath": "cmd/myapp/"
}
```

If `GoToolPath` is not configured, Bolt searches for `go` in your system PATH.

## Usage

### Format all Go files

```powershell
.\bolt.ps1 format
# or using alias
.\bolt.ps1 fmt
```

### Lint Go code

```powershell
.\bolt.ps1 lint
```

### Run tests

```powershell
.\bolt.ps1 test
```

### Full build pipeline

Runs format → lint → test → build:

```powershell
.\bolt.ps1 build
```

### Skip dependencies (faster iteration)

```powershell
.\bolt.ps1 build -Only
```

### Preview execution plan

```powershell
.\bolt.ps1 build -Outline
```

## Docker Fallback

If Go is not installed, tasks automatically use Docker:

```powershell
# No local Go? No problem!
.\bolt.ps1 format    # Uses Docker: golang:1.22-alpine
.\bolt.ps1 build     # Automatically falls back to Docker
```

**Docker behavior:**
- Uses `golang:1.22-alpine` container image
- Mounts your project directory as `/project`
- Executes Go commands inside container
- Build output appears in your local `bin/` directory
- **Note**: Docker builds Linux binaries (not Windows .exe files)

**Module dependencies:**
- Go automatically downloads dependencies from go.mod on first use
- No separate `go mod download` step needed

## Task Details

### Format Task

Uses `go fmt` to format Go source files according to the standard Go formatting guidelines.

- Formats all `.go` files in the configured path
- Reports which files were formatted
- Exit code 0 on success, 1 on failure

### Lint Task

Uses `go vet` to examine Go code and report suspicious constructs.

- Checks for common programming errors
- Reports errors and warnings
- Exit code 0 on success, 1 on errors

### Test Task

Runs Go tests using `go test -v ./...`

- Executes all tests in the project
- Verbose output showing test results
- Exit code 0 if all tests pass, 1 if any fail

### Build Task

Builds the Go application into a binary.

- Dependencies: format, lint, test (run automatically)
- Output directory: `bin/` in the Go project path
- Binary name derived from `go.mod` module name
- Cross-platform binary extension handling (`.exe` on Windows)
- Displays binary size after successful build

## Example Project Structure

```
myproject/
├── .build/                    # Bolt task files
│   ├── Invoke-Format.ps1
│   ├── Invoke-Lint.ps1
│   ├── Invoke-Test.ps1
│   └── Invoke-Build.ps1
├── bolt.ps1                   # Bolt orchestrator
├── bolt.settings.json           # Optional configuration
└── src/                       # Your Go code (configurable)
    ├── go.mod
    ├── main.go
    └── main_test.go
```

## Testing

This package includes comprehensive tests:

- `tests/Tasks.Tests.ps1` - Task structure validation
- `tests/Integration.Tests.ps1` - End-to-end integration tests
- `tests/app/` - Example Go application

Run tests with:

```powershell
Invoke-Pester -Path packages/.build-golang/tests/ -Tag Golang-Tasks
```

## Troubleshooting

### Go CLI not found

Error: `Go CLI not found. Please install: https://go.dev/doc/install`

**Solution**:
1. **Install Go**: https://go.dev/doc/install
2. **Verify installation**: `go version`
3. **Configure explicit path**: Add `GoToolPath` to `bolt.settings.json`
4. **Use Docker**: Install Docker for automatic fallback

### No Go files found

Warning: `No Go files found to format/lint/test.`

**Solution**: 
1. Check your `bolt.settings.json` if you're using a custom path
2. Ensure your Go files are in the expected directory
3. Verify the path is relative to your project root

### Tests not running

If `go test` doesn't show output, this is normal - Go buffers test output in PowerShell. The task will still report success/failure correctly.

## Contributing

Contributions are welcome! See the main [CONTRIBUTING.md](../../CONTRIBUTING.md) for guidelines.

## License

MIT License - See [LICENSE](../../LICENSE) for details.
