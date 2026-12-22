#!/usr/bin/env bash
# No log or span field named like a secret: `info!(password, ...)` or `info!("{token}")` prints the
# value, and only a `SecretString` hides it. The last word of the name decides, so `token_set`,
# `password_len`, `secret_name` and `has_token` pass. If the value is safe, name the field after what it holds.
# Looks at the tracing macros in tracked .rs files, outside comments. A value logged under a harmless name is not
# found: keep secrets in `SecretString`.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
# shellcheck disable=SC2016 # the $ belong to perl
hits=$(git ls-files -z --cached --others --exclude-standard -- '*.rs' | xargs -0 -r perl -0777 -ne '
  my $secret = qr/(?!(?:has|is)_)(?:\w*_)?(?:password|passwd|passphrase|secret|token|api_?key|private_key|signing_key|credentials?|authorization|cookie)/i;
  my $str = qr/b?"(?:\\.|[^"\\])*"|b?r(#*)".*?"\g{-1}/s;
  my $src = $_;
  # The same text with comments and what is inside strings and characters blanked out: every offset
  # still fits, and a parenthesis or // in a string means nothing.
  (my $code = $src) =~ s{$str|\x27(?:\\[^\x27]+|\\\x27|[^\\\x27])\x27|//[^\n]*|/\*.*?\*/}{(my $c = $&) =~ s/[^\n]/ /g; $c}gse;
  while ($code =~ /\b(?:trace|debug|info|warn|error|event|(?:trace_|debug_|info_|warn_|error_)?span)!\s*(\((?:[^()]|(?1))*\))/g) {
    my ($from, $to) = ($-[1], $+[1]);
    my $line = 1 + (substr($src, 0, $-[0]) =~ tr/\n//);
    my ($args, $text, $name) = (substr($code, $from + 1, $to - $from - 2), substr($src, $from, $to - $from));
    # A captured value: "... {token} ..." or {token:?}
    while ($text =~ /($str)/gs) { my $s = $1; $name //= $1 if $s =~ /(?<!\{)\{($secret)(?::[^}]*)?\}/; }
    1 while $args =~ s/\([^()]*\)|\[[^\[\]]*\]/ /; # what a call or a macro inside gets is not logged
    # A field: `name = value`, or `name`, `%name`, `?self.name` on its own between commas.
    for my $field (split /,/, $args) {
      $name //= $1 if $field =~ /^\s*(?:[\w.]+\.)?($secret)\s*=(?!=)/ || $field =~ /^\s*[%?]?&?(?:\w+\.)*($secret)\s*$/;
    }
    print "$ARGV:$line: $name\n" if defined $name;
  }')
[[ -z $hits ]] || { printf 'log-fields: these log a value named like a secret. Drop it, or log what you need to know about it (token_set = token.is_some()):\n%s\n' "$hits" >&2; exit 1; }
