To build the Ruby gem ruby_postal using a source-compiled version of libpostal, you’ll need several specific components from the compiled libpostal directory.

⸻

✅ Required Files and Structure from libpostal (for ruby_postal)

ruby_postal is a native Ruby extension that binds to libpostal, a C library for parsing and formatting address data. If you’ve compiled libpostal from source (rather than installing via make install), here’s what you need:

⸻

1. Header Files

These are needed to compile the native Ruby extension code.
	•	Required folder:

<libpostal_root>/src/libpostal/

	•	This directory contains headers like:
	•	libpostal.h
	•	address_parser.h
	•	language_classifier.h

💡 These should be passed as an include path during compilation.

⸻

2. Compiled Shared Library

The dynamic library file is needed for both linking and runtime.
	•	Typically:

<libpostal_root>/src/.libs/libpostal.so   (Linux)
<libpostal_root>/src/.libs/libpostal.dylib (macOS)

	•	These can be symlinked or copied to a known location, or pointed to via environment variables.

⸻

3. Language and Model Data

The NLP models used by libpostal must be initialized at runtime.
	•	Normally installed to /usr/local/share/libpostal when running make install.
	•	If you’re not installing globally, make sure these are downloaded and available:

<libpostal_root>/data/
├── parser/
├── language_classifier/
├── libpostal/
└── ... (other model folders)

	•	At runtime, the environment variable LIBPOSTAL_DATA_DIR can be used to point to this folder.

⸻

🔧 Setting up for ruby_postal build

Step-by-step if you compiled libpostal locally:

export LIBPOSTAL_DIR=/path/to/libpostal
export LIBPOSTAL_LIBDIR=$LIBPOSTAL_DIR/src/.libs
export LIBPOSTAL_INCLUDEDIR=$LIBPOSTAL_DIR/src/libpostal
export LIBPOSTAL_DATA_DIR=$LIBPOSTAL_DIR/data

Then, build the gem:

gem install ruby_postal -- --with-libpostal-dir=$LIBPOSTAL_DIR

Or if you’re using Bundler:

bundle config build.ruby_postal --with-libpostal-dir=$LIBPOSTAL_DIR
bundle install

⸻

✅ Summary Checklist

Requirement	Location
Header files	$LIBPOSTAL_INCLUDEDIR → src/libpostal/
Shared library (.so)	$LIBPOSTAL_LIBDIR → src/.libs/libpostal.so
Model data	$LIBPOSTAL_DATA_DIR → data/ directory
Env vars set	LIBPOSTAL_DIR, LIBPOSTAL_LIBDIR, etc.

⸻

🧪 Verification

After build, verify with:

require 'ruby_postal'
puts Postal.parse_address("781 Franklin Ave Crown Heights Brooklyn NYC NY 11216 USA")

You should get back a parsed address hash.

⸻

Let me know if you’re installing in a non-standard environment (e.g., Alpine, Docker, Windows WSL) or hitting linker issues — happy to help troubleshoot further.
