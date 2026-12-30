#!/usr/bin/perl
# The scan behind bin/fence. Arguments: MODE ROOT RANGE WORDFILE ALLOWFILE
#   MODE list    flag tracked files and paths that hold a word from WORDFILE; prints the place, never the word
#   MODE public  flag private IPv4 addresses, real-looking emails and op:// paths that ALLOWFILE doesn't allow
#   RANGE        empty: scan ROOT's tracked files as they are; else a `git log` revision spec: scan only the
#                lines those commits add (a merge: only lines new against every parent) and every path they touch
# Output names the place only: file and line, and for a path hit the path with the word hidden. A public scan
# names the kind of value, never the value, because its output lands in a public CI log. A symlink is judged by
# the target text it stores and is never followed.
# Words match as the kit's export scan matches them: literal, any capitalisation, and no ASCII letter, digit or
# underscore may touch either end, so "ban" is not found inside "banana". Exits 1 on a hit or when anything
# cannot be read, so a scan that did not finish never passes.
use strict; use warnings;
my ($mode, $root, $range, $wordfile, $allowfile) = @ARGV;
my $bad = 0; my $hits = 0;
$SIG{__WARN__} = sub { $bad = 1; print STDERR "fence: $_[0]" };

sub read_lines { # <file> : its non-blank, non-comment lines
  my ($f) = @_; my @l;
  open my $h, "<:raw", $f or die "cannot read $f\n";
  while (my $line = <$h>) { $line =~ s/\r?\n\z//; push @l, $line if length $line && $line !~ /^#/ }
  close $h or die "cannot read $f\n";
  return @l;
}

my ($words, $edge);
if ($mode eq "list") {
  my @w = read_lines($wordfile);
  exit 0 unless @w;
  my $alt = join "|", map { quotemeta } sort { length($b) <=> length($a) } @w;
  $words = qr/(?<![A-Za-z0-9_])(?:$alt)(?![A-Za-z0-9_])/i;
}
my %allow = $mode eq "public" && $allowfile ne "" ? map { lc($_) => 1 } read_lines($allowfile) : ();

# The values that are fine in a public repository: a placeholder, or a no-reply address.
sub placeholder_email {
  my ($local, $domain) = (lc $_[0], lc $_[1]);
  return 1 if $domain =~ /(^|\.)(example\.(com|org|net)|invalid|test|example|localhost)$/ || $domain eq "localhost";
  return 1 if $domain =~ /(^|\.)noreply\.github\.com$/ || $local =~ /^(\d+\+)?[a-z0-9._-]*no-?reply$/;
  return 1 if $local eq "git" && $domain =~ /^(github\.com|gitlab\.com|bitbucket\.org)$/;
  return 0;
}
sub placeholder_op {
  my ($path) = @_;
  return 1 if $path eq "" || $path =~ m{^[./<\$\{]};
  my ($vault) = split m{/}, $path;
  return lc($vault) =~ /^(vault|v|example|example-vault|my-?vault|your-?vault|name)$/ ? 1 : 0;
}

# What a public scan finds on one line: [kind, value] pairs.
sub public_findings {
  my ($line) = @_; my @f;
  while ($line =~ /(?<![0-9.])((\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3}))(?![0-9]|\.[0-9])/g) {
    my ($ip, @o) = ($1, $2, $3, $4, $5);
    next if grep { $_ > 255 } @o;
    my ($a, $b) = @o;
    push @f, ["private IPv4 address", $ip]
      if $a == 10 || ($a == 192 && $b == 168) || ($a == 172 && $b >= 16 && $b <= 31) || ($a == 100 && $b >= 64 && $b <= 127);
  }
  while ($line =~ /([A-Za-z0-9._%+-]+)@([A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,})/g) {
    push @f, ["email address", "$1\@$2"] unless placeholder_email($1, $2);
  }
  while ($line =~ m{op:/{2}([^\s"'`)<>\]\\|,;]*)}g) {
    push @f, ["op:// path", "op://$1"] unless placeholder_op($1);
  }
  return grep { !$allow{lc $_->[1]} } @f;
}

sub mask { my ($p) = @_; $p =~ s/$words/***/g; return $p }
# A path as it may be printed: in a word scan, with the words hidden.
sub shown { my ($p) = @_; return $mode eq "list" ? mask($p) : $p }

# Reports one hit; $where is the file or commit prefix, $line the line number or undef for a path.
sub hit { my ($text) = @_; $hits++; print "$text\n" or exit 1 }

sub scan_line { # <label> <line text> <line number>
  my ($label, $text, $n) = @_;
  if ($mode eq "list") { hit("$label:$n") if $text =~ $words }
  else { hit("$label:$n: $_->[0]") for public_findings($text) }
}

sub scan_file { # <path relative to root>
  my ($rel) = @_;
  my $full = "$root/$rel";
  if (-l $full) { # the stored target text is what git tracks; the file it points at is not this repository's
    my $target = readlink $full;
    if (defined $target) { scan_line(shown($rel), $target, 1) } else { $bad = 1; print STDERR "fence: cannot read " . shown($rel) . "\n" }
    return;
  }
  return unless -f $full;
  open my $h, "<:raw", $full or do { $bad = 1; print STDERR "fence: cannot read " . shown($rel) . "\n"; return };
  while (my $l = <$h>) { scan_line(shown($rel), $l, $.) }
  close $h;
}

sub git_pipe { # <args> : a pipe from git run in ROOT, its quoting of odd paths off
  open my $p, "-|", "git", "-C", $root, "-c", "core.quotepath=off", @_ or die "cannot run git\n";
  return $p;
}

if ($range eq "") {
  my $p = git_pipe("ls-files", "-z"); local $/ = "\0";
  my @files = <$p>; chomp @files;
  close $p or die "git ls-files failed in $root\n";
  local $/ = "\n";
  for my $rel (sort @files) {
    if ($mode eq "list" && $rel =~ $words) { hit(mask($rel) . " (path)"); next }
    scan_file($rel);
  }
} else {
  # Lines: --cc keeps a merge's diff to what no parent had ("++"), where plain -p shows a merge nothing.
  my $p = git_pipe("log", "--cc", "-p", "-U0", "--no-renames", "--no-color", "--format=commit %h", split(" ", $range));
  my ($commit, $path, $n, $inhunk, $parents) = ("", "", 0, 0, 1);
  while (my $l = <$p>) {
    chomp $l;
    if ($l =~ /^commit ([0-9a-f]+)$/) { ($commit, $path, $n, $inhunk) = ($1, "", 0, 0); next }
    if ($l =~ /^diff /) { ($path, $inhunk) = ("", 0); next } # a content line always starts with a +, - or space
    if ($l =~ /^(@@+) .* \+(\d+)(?:,\d+)? @@/) { ($parents, $n, $inhunk) = (length($1) - 1, $2, 1); next }
    if (!$inhunk) {
      if ($l =~ m{^\+\+\+ b/(.*?)\t?$}) { $path = $1 } elsif ($l =~ m{^\+\+\+ /dev/null}) { $path = "" }
      next;
    }
    next if $l =~ /^\\/ || $path eq "";
    my $mark = substr($l, 0, $parents);
    next if $mark =~ /-/; # gone from the result: it has no line number there
    scan_line("$commit:" . shown($path), substr($l, $parents), $n) if $mark eq "+" x $parents;
    $n++;
  }
  close $p or die "git log failed in $root\n";
  if ($mode eq "list") {
    # Paths: every path a commit touches, in any merge parent's diff too, so an empty, binary, mode-only or
    # symlink change is covered, and the word in a name is found even where no line is added.
    my $q = git_pipe("log", "-m", "--name-only", "--no-renames", "-z", "--format=%x01%h", split(" ", $range));
    local $/ = undef; my $all = <$q>; close $q or die "git log failed in $root\n";
    my %seen; my $c = "";
    for my $tok (split /\0/, $all) {
      if ($tok =~ s/^\x01([0-9a-f]+)\n?//) { $c = $1; next if $tok eq "" }
      next if $seen{"$c\0$tok"}++;
      hit("$c:" . mask($tok) . " (path)") if $tok =~ $words;
    }
  }
}
exit($bad || $hits ? 1 : 0);
