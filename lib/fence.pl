#!/usr/bin/perl
# The scan behind bin/fence. Arguments: MODE ROOT RANGE WORDFILE ALLOWFILE
#   MODE list    flag tracked files and paths that hold a word from WORDFILE; prints the place, never the word
#   MODE public  flag private IPv4 addresses, real-looking emails and op:// paths that ALLOWFILE doesn't allow
#   RANGE        empty: scan ROOT's tracked files as they are; else a `git log` revision spec: scan only the
#                lines those commits add or change (a merge: only lines new against every parent), the whole of a
#                changed file git treats as binary, and every path they add that no parent had; read from git's
#                plumbing (rev-list, diff-tree, cat-file), whose output no user setting changes
# Output names the place only: file and line, and for a path hit the path with the word hidden. A public scan
# names the kind of value, never the value, because its output lands in a public CI log. A symlink is judged by
# the target text it stores and is never followed.
# Words match as the kit's export scan matches them: literal, any capitalisation, and no ASCII letter, digit or
# underscore may touch either end, so "ban" is not found inside "banana". Exits 1 on a hit or when anything
# cannot be read, so a scan that did not finish never passes.
use strict; use warnings; use File::Temp qw(tempfile);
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
# In a public scan a path may itself hold a private value, so those are hidden too.
sub shown {
  my ($p) = @_;
  return mask($p) if $mode eq "list";
  $p =~ s/\Q$_->[1]\E/***/g for public_findings($p);
  return $p;
}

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
  # A folder on the way that is a link would send the read outside this repository: the scan cannot vouch for it.
  my @parts = split m{/}, $rel; pop @parts; my $dir = $root;
  for my $part (@parts) {
    $dir .= "/$part";
    if (-l $dir) { $bad = 1; print STDERR "fence: cannot read " . shown($rel) . ": a folder on its path is a link\n"; return }
  }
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

# The path in a patch label: git quotes a name holding a tab, newline, quote or backslash as "b/...", with C escapes.
sub label_path {
  my ($label) = @_;
  if ($label =~ /^"(.*)"$/s) {
    my $q = $1;
    $q =~ s{\\(?:([0-7]{3})|([abfnrtv\\"]))}{ defined $1 ? chr(oct $1) : { a=>"\a", b=>"\b", f=>"\f", n=>"\n", r=>"\r", t=>"\t", v=>"\x0b", "\\"=>"\\", "\""=>"\"" }->{$2} }ge;
    $label = $q;
  }
  return $label =~ m{^b/(.*)$}s ? $1 : "";
}

# The path in a "diff --git a/P b/P" or "diff --cc P" line, or "" when it cannot be told.
sub header_path {
  my ($l) = @_;
  if ($l =~ /^diff --(?:cc|combined) (.*)$/) { my $p = $1; return $p =~ /^"/ ? label_path('"b/' . substr($p, 1)) : $p }
  if ($l =~ /^diff --git (.*)$/) {
    my $rest = $1;
    return label_path($1) if $rest =~ /^"(?:[^"\\]|\\.)*" ("(?:[^"\\]|\\.)*")$/s;
    return "" if length($rest) % 2 == 0;
    my $half = (length($rest) - 1) / 2;
    my ($a, $b) = (substr($rest, 0, $half), substr($rest, $half + 1));
    return "" unless $a =~ m{^a/(.*)$}s;
    my $from = $1;
    return "" unless $b =~ m{^b/(.*)$}s;
    return $from eq $1 ? $from : "";
  }
  return "";
}

sub tree_pipe { # <file of commit ids> <diff-tree options> : diff-tree for each id in the file, no shell
  my ($file, @opts) = @_;
  my $pid = open(my $p, "-|") // die "cannot run git\n";
  if (!$pid) {
    open STDIN, "<", $file or exit 127;
    exec "git", "-C", $root, "-c", "core.quotepath=off", "diff-tree", "--stdin", "--root", "--no-renames", @opts or exit 127;
  }
  return $p;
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
    if ($mode eq "public") { my @f = public_findings($rel); if (@f) { hit(shown($rel) . " (path): $_->[0]") for @f; next } }
    scan_file($rel);
  }
} else {
  # The commits come from rev-list and their changes from diff-tree: plumbing, so a user's diff settings (a
  # missing b/ prefix, colour, an external diff or text filter) cannot change what is parsed.
  my $rl = git_pipe("rev-list", split(" ", $range));
  my @shas = <$rl>; chomp @shas;
  close $rl or die "git rev-list failed in $root\n";
  if (@shas) {
    my ($fh, $shafile) = tempfile(UNLINK => 1);
    print $fh "$_\n" for @shas;
    close $fh or die "cannot write a temporary file\n";

    # Records first: every path a commit changes, with its mode and object names. --no-abbrev keeps the names whole.
    my $q = tree_pipe($shafile, "-z", "--raw", "--cc", "-r", "--no-abbrev", "--no-ext-diff");
    my $all = do { local $/ = undef; <$q> };
    close $q or die "git diff-tree failed in $root\n";
    my ($c, $pending, @recs) = ("", undef);
    for my $tok (split /\0/, $all) {
      if (defined $pending) { # the path of the record just read
        my %r = (%$pending, c => $c, path => $tok);
        # Only a path no parent had counts as new. A deleted path, or one a merge inherits from a parent that is
        # already published, was either found when it arrived or is not this push's to answer for.
        hit("$c:" . mask($tok) . " (path)") if $mode eq "list" && $r{new} && $tok =~ $words;
        push @recs, \%r; $pending = undef; next;
      }
      if ($tok =~ /^(:+)(.*)$/) {
        my ($k, @f) = (length($1), split(" ", $2));
        # fields: k parent modes, the result's mode, k+1 object names (parents, then the result), k status letters
        my @parent_oids = @f[$k + 1 .. 2 * $k];
        $pending = {
          k => $k, mode => $f[$k], oid => $f[2 * $k + 1],
          new => ((grep { $_ ne "000000" } @f[0 .. $k - 1]) == 0 && $f[$k] ne "000000" ? 1 : 0),
          changed => ((grep { $_ eq $f[2 * $k + 1] } @parent_oids) == 0 ? 1 : 0),
        };
        next;
      }
      $c = substr($tok, 0, 7) if $tok =~ /^[0-9a-f]{40}$/;
    }

    # Lines: --cc keeps a merge's diff to what no parent had ("++").
    my $p = tree_pipe($shafile, "-p", "--cc", "-U0", "--no-ext-diff", "--no-textconv", "--no-color");
    my ($commit, $path, $n, $inhunk, $parents) = ("", "", 0, 0, 1);
    my (%section, %binary);
    while (my $l = <$p>) {
      chomp $l;
      if ($l =~ /^([0-9a-f]{40})$/) { ($commit, $path, $n, $inhunk) = (substr($1, 0, 7), "", 0, 0); next }
      if ($l =~ /^diff /) { # a content line always starts with a +, - or space
        ($path, $inhunk) = (header_path($l), 0);
        $section{"$commit\0$path"} = 1 if $path ne "";
        next;
      }
      if ($l =~ /^(@@+) .* \+(\d+)(?:,\d+)? @@/) { ($parents, $n, $inhunk) = (length($1) - 1, $2, 1); next }
      if (!$inhunk) {
        if ($l =~ m{^\+\+\+ (.*?)\t?$}) { my $label = $1; $path = $label eq "/dev/null" ? "" : label_path($label) }
        elsif ($l =~ /^(Binary files |GIT binary patch)/) {
          # No text hunks: git calls this file binary, whatever its content, so it is read whole below.
          if ($path eq "") { $bad = 1; print STDERR "fence: cannot tell which file a binary change of commit $commit is in\n" }
          else { $binary{"$commit\0$path"} = 1 }
        }
        next;
      }
      next if $l =~ /^\\/;
      my $mark = substr($l, 0, $parents);
      next if $mark =~ /-/; # gone from the result: it has no line number there
      if ($mark eq "+" x $parents) {
        # A label that could not be read must stop the scan: its lines would otherwise go unchecked.
        if ($path eq "") { $bad = 1; print STDERR "fence: cannot tell which file line $n of commit $commit belongs to\n" }
        else { scan_line("$commit:" . shown($path), substr($l, $parents), $n) }
      }
      $n++;
    }
    close $p or die "git diff-tree failed in $root\n";

    # Files the patch gave no text for are read whole, as a standalone scan reads them: any changed file git
    # called binary, and any file a one-parent commit changed that has no section in the patch at all.
    for my $r (@recs) {
      next unless $r->{changed} && $r->{mode} =~ /^(100644|100755|120000)$/;
      my $key = "$r->{c}\0$r->{path}";
      next unless $binary{$key} || ($r->{k} == 1 && !$section{$key});
      my $bp = git_pipe("cat-file", "blob", $r->{oid});
      my $line = 0;
      while (my $text = <$bp>) { scan_line("$r->{c}:" . shown($r->{path}), $text, ++$line) }
      close $bp or do { $bad = 1; print STDERR "fence: cannot read a file of commit $r->{c}\n" };
    }
  }
}
exit($bad || $hits ? 1 : 0);
