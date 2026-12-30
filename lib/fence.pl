#!/usr/bin/perl
# The scan behind bin/fence. Arguments: MODE ROOT RANGE WORDFILE ALLOWFILE
#   MODE list    flag tracked files and paths that hold a word from WORDFILE; prints the place, never the word
#   MODE public  flag private IPv4 addresses, real-looking emails and op:// paths that ALLOWFILE doesn't allow
#   RANGE        empty: scan ROOT's tracked files as they are; else a `git log` revision spec: scan only the
#                lines and paths those commits add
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

# Reports one hit; $where is the file or commit prefix, $line the line number or undef for a path.
sub hit { my ($text) = @_; $hits++; print "$text\n" or exit 1 }

sub scan_line { # <label> <line text> <line number>
  my ($label, $text, $n) = @_;
  if ($mode eq "list") { hit("$label:$n") if $text =~ $words }
  else { hit("$label:$n: $_->[0] $_->[1]") for public_findings($text) }
}

sub scan_file { # <path relative to root>
  my ($rel) = @_;
  my $full = "$root/$rel";
  return if -l $full || !-f $full;
  open my $h, "<:raw", $full or do { $bad = 1; print STDERR "fence: cannot read $rel\n"; return };
  while (my $l = <$h>) { scan_line($rel, $l, $.) }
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
  my $p = git_pipe("log", "-p", "-U0", "--no-renames", "--no-color", "--format=commit %h", split(" ", $range));
  my ($commit, $path, $n) = ("", "", 0); my %seen;
  while (my $l = <$p>) {
    chomp $l;
    if ($l =~ /^commit ([0-9a-f]+)$/) { ($commit, $path, $n) = ($1, "", 0); next }
    if ($l =~ m{^\+\+\+ b/(.*)$}) {
      $path = $1; $n = 0;
      hit("$commit:" . mask($path) . " (path)") if $mode eq "list" && $path =~ $words && !$seen{"$commit\0$path"}++;
      next;
    }
    if ($l =~ /^\+\+\+ /) { $path = ""; next }
    if ($l =~ /^@@ -\S+ \+(\d+)/) { $n = $1; next }
    next unless $path ne "" && $l =~ /^\+/;
    scan_line("$commit:$path", substr($l, 1), $n++);
  }
  close $p or die "git log failed in $root\n";
}
exit($bad || $hits ? 1 : 0);
