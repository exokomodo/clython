;;;; Unit tests for py-repr string escaping.
;;;;
;;;; repr() must round-trip: eval(repr(x)) == x. That means escaping
;;;; backslashes and control characters, and picking a quote character the
;;;; string body does not contain. See issue #221.
;;;;
;;;; Expected values below are the literal bytes CPython 3.12 prints for
;;;; repr(x), transcribed into CL string syntax (so CL "'a\\nb'" is the
;;;; six characters ' a \ n b ').

(in-package :clython.test)

(defun repr-of (cl-string)
  "py-repr of a py-str built from CL-STRING."
  (clython.runtime:py-repr (clython.runtime:make-py-str cl-string)))

(defun ctrl (code)
  "One-character CL string holding the character with code CODE."
  (string (code-char code)))

;;; --- Quote selection (CPython rules 1 and 2) ---

(deftest repr-str-plain-uses-single-quotes (:suite "repr")
  (assert-equal "'abc'" (repr-of "abc"))
  (assert-equal "''" (repr-of "")))

(deftest repr-str-single-quote-switches-to-double (:suite "repr")
  "Contains ' and no \" → CPython uses double quotes rather than escaping."
  (assert-equal "\"a'b\"" (repr-of "a'b"))
  (assert-equal "\"'\"" (repr-of "'")))

(deftest repr-str-double-quote-stays-single (:suite "repr")
  "Contains \" but no ' → single quotes, \" left unescaped."
  (assert-equal "'a\"b'" (repr-of "a\"b"))
  (assert-equal "'\"'" (repr-of "\"")))

(deftest repr-str-both-quotes-escapes-single (:suite "repr")
  "Contains both → single quotes, and ' gets backslash-escaped (rule 3)."
  (assert-equal "'a\\'b\"c'" (repr-of "a'b\"c")))

;;; --- Escape sequences (CPython rule 4) ---

(deftest repr-str-escapes-newline (:suite "repr")
  (assert-equal "'a\\nb'" (repr-of (format nil "a~Cb" #\Newline))))

(deftest repr-str-escapes-tab (:suite "repr")
  (assert-equal "'a\\tb'" (repr-of (format nil "a~Cb" #\Tab))))

(deftest repr-str-escapes-carriage-return (:suite "repr")
  (assert-equal "'a\\rb'" (repr-of (format nil "a~Cb" #\Return))))

(deftest repr-str-doubles-backslash (:suite "repr")
  "repr(chr(92)) is four characters: ' \\ \\ '"
  (assert-equal "'\\\\'" (repr-of "\\")))

(deftest repr-str-escapes-backslash-before-other-escapes (:suite "repr")
  "A literal backslash followed by a literal 'n' must render as \\\\n, not \\n.
   This is the ordering trap: escaping backslash last would turn the
   backslash inserted for \\n into \\\\n and corrupt real newlines."
  (assert-equal "'\\\\n'" (repr-of "\\n"))
  ;; Literal backslash + real newline → '\\\n' (escaped backslash, then \n).
  (assert-equal "'\\\\\\n'" (repr-of (format nil "\\~C" #\Newline))))

(deftest repr-str-escapes-nonprintables-as-hex (:suite "repr")
  (assert-equal "'\\x00'" (repr-of (ctrl 0)))
  (assert-equal "'\\x07'" (repr-of (ctrl 7)))    ; bell
  (assert-equal "'\\x08'" (repr-of (ctrl 8)))    ; backspace
  (assert-equal "'\\x0b'" (repr-of (ctrl 11)))   ; vertical tab
  (assert-equal "'\\x0c'" (repr-of (ctrl 12)))   ; form feed
  (assert-equal "'\\x1b'" (repr-of (ctrl 27)))   ; escape
  (assert-equal "'\\x7f'" (repr-of (ctrl 127)))) ; delete

(deftest repr-str-hex-escapes-are-lowercase (:suite "repr")
  "CPython emits \\xa0, not \\xA0."
  (assert-equal "'\\xa0'" (repr-of (ctrl 160))))

(deftest repr-str-keeps-printable-non-ascii (:suite "repr")
  "Printable non-ASCII is emitted as-is — CPython does not escape it."
  (assert-equal "'é'" (repr-of (ctrl 233)))
  (assert-equal "'日'" (repr-of (ctrl #x65E5))))

(deftest repr-str-escapes-nonprintable-above-ascii (:suite "repr")
  "Non-printable beyond U+00FF uses \\uNNNN; beyond U+FFFF uses \\UNNNNNNNN."
  (assert-equal "'\\u2028'" (repr-of (ctrl #x2028)))   ; line separator (Zl)
  (assert-equal "'\\u200b'" (repr-of (ctrl #x200B)))   ; zero-width space (Cf)
  (assert-equal "'\\U0010fffe'" (repr-of (ctrl #x10FFFE))))

(deftest repr-str-space-is-printable (:suite "repr")
  "ASCII space is category Zs but CPython treats it as printable."
  (assert-equal "'a b'" (repr-of "a b")))

;;; --- Shared container path ---

(deftest repr-list-escapes-elements (:suite "repr")
  "Containers repr their elements, so they inherit the escaping."
  (let ((lst (clython.runtime:make-py-list
              (list (clython.runtime:make-py-str (format nil "a~Cb" #\Newline))))))
    (assert-equal "['a\\nb']" (clython.runtime:py-repr lst))))

(deftest repr-list-escapes-quotes-in-elements (:suite "repr")
  (let ((lst (clython.runtime:make-py-list
              (list (clython.runtime:make-py-str "a'b")))))
    (assert-equal "[\"a'b\"]" (clython.runtime:py-repr lst))))

(deftest repr-tuple-escapes-elements (:suite "repr")
  (let ((tup (clython.runtime:make-py-tuple
              (list (clython.runtime:make-py-str (format nil "a~Cb" #\Tab))))))
    (assert-equal "('a\\tb',)" (clython.runtime:py-repr tup))))

(deftest repr-dict-escapes-string-keys-and-values (:suite "repr")
  "Dict keys go through repr-dict-key, a separate path that also had the bug."
  (let ((d (clython.runtime:make-py-dict)))
    (clython.runtime:py-setitem d
                                (clython.runtime:make-py-str "a'b")
                                (clython.runtime:make-py-str (format nil "x~Cy" #\Tab)))
    (assert-equal "{\"a'b\": 'x\\ty'}" (clython.runtime:py-repr d))))

;;; --- Round-tripping: eval(repr(x)) == x ---

(defun repr-round-trips-p (cl-string)
  "True when the repr of CL-STRING, re-read as a Python expression, yields it back.
   Uses py-eval-expr because py-eval returns None for a module-level
   expression statement."
  (multiple-value-bind (result ok)
      (clython:py-eval-expr (repr-of cl-string) (clython.scope:make-global-env))
    (and ok
         (typep result 'clython.runtime:py-str)
         (string= cl-string (clython.runtime:py-str-value result)))))

(deftest repr-round-trips-through-eval (:suite "repr")
  "The whole point of repr: its output must be valid Python that reads back
   as the original string. Every one of these failed before #221."
  (dolist (s (list "abc"
                   ""
                   "a b"
                   "a'b"
                   "a\"b"
                   "a'b\"c"
                   "\\"
                   "\\n"
                   (format nil "a~Cb" #\Newline)
                   (format nil "a~Cb" #\Tab)
                   (format nil "a~Cb" #\Return)
                   (ctrl 0)
                   (ctrl 7)
                   (ctrl 127)
                   (ctrl 160)
                   (ctrl 233)
                   (ctrl #x2028)))
    (assert-true (repr-round-trips-p s)
                 (format nil "repr did not round-trip for ~S (repr was ~A)"
                         s (repr-of s)))))
