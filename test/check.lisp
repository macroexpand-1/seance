;;;; check.lisp: every check, each in its own process.
;;;;
;;;;   sbcl --non-interactive --load test/check.lisp
;;;;
;;;; make test, CI and the pre-push hook (.githooks/pre-push) all run this
;;;; file, so the three run the same checks. It stops at the first failing
;;;; check and exits 1; it exits 0 when every check passes.
;;;;
;;;; Each check is one leaf target of the Makefile, which knows where sly and
;;;; gptel live. A check never runs `make test`, since that target runs this
;;;; file.
;;;;
;;;; Every check has a deadline. A check still running at its deadline is
;;;; killed and reported as timed out, so a hang fails the run instead of
;;;; stalling it.

(require :asdf)

(defpackage #:seance-check
  (:use #:common-lisp))

(in-package #:seance-check)

(defstruct check
  (name nil :read-only t)
  (command nil :read-only t)
  (deadline-seconds nil :read-only t))

(defparameter *root*
  (uiop:pathname-parent-directory-pathname
   (uiop:pathname-directory-pathname *load-truename*))
  "The repository root. Every check runs from here.")

;;; Checks

(defun make-target-check (name target)
  (make-check :name name
              :command (list "make" target)
              :deadline-seconds 600))

(defparameter *checks*
  (list (make-target-check "image side tests" "test-lisp")
        (make-target-check "byte-compile, warnings as errors" "compile")
        (make-target-check "Emacs side tests" "test-elisp"))
  "Every check, in the order they run, fast ones first.")

;;; Running

(defun seconds-since (start)
  "Whole seconds since START, in internal real time"
  (floor (- (get-internal-real-time) start) internal-time-units-per-second))

(defun wait-for-exit (process check)
  "Poll PROCESS, which runs CHECK, until it exits. Returns :exited, or :timed-out once
CHECK's deadline passes"
  (loop with start = (get-internal-real-time)
        unless (uiop:process-alive-p process)
          return :exited
        when (> (seconds-since start) (check-deadline-seconds check))
          return :timed-out
        do (sleep 1/10)))

(defun run-check (check)
  "Run CHECK in its own process and kill it at its deadline. Returns :passed,
:failed or :timed-out"
  (format t "~&~%=== ~a ===~%" (check-name check))
  (finish-output)
  (let ((process (uiop:launch-program (check-command check)
                                      :directory *root*
                                      :output :interactive
                                      :error-output :interactive)))
    (ecase (wait-for-exit process check)
      (:exited
       (if (zerop (uiop:wait-process process)) :passed :failed))
      (:timed-out
       (uiop:terminate-process process :urgent t)
       (uiop:wait-process process)
       :timed-out))))

(defun run-checks (checks)
  "Run CHECKS in order and stop at the first that does not pass. Returns
:passed, or :failed or :timed-out with that check as a second value."
  (dolist (check checks :passed)
    (let ((outcome (run-check check)))
      (unless (eq outcome :passed)
        (return (values outcome check))))))

(defun report-and-exit (outcome &optional check)
  (ecase outcome
    (:passed
     (format t "~&~%=== all ~d checks passed ===~%" (length *checks*))
     (uiop:quit 0))
    (:failed
     (format t "~&~%=== FAILED: ~a ===~%" (check-name check))
     (uiop:quit 1))
    (:timed-out
     (format t "~&~%=== TIMED OUT after ~ds: ~a ===~%"
             (check-deadline-seconds check) (check-name check))
     (uiop:quit 1))))

(multiple-value-call #'report-and-exit (run-checks *checks*))
