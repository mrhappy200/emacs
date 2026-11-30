;;; rnote.el --- Insert images in a document using rnote -*- lexical-binding: t; -*-

;; Version: 0.0.1
;; Package-Requires: ((emacs "27.1"))
;; Keywords: multimedia, tex, convenience

;;; Commentary:
;; Code copied and adjusted from foxfriday's ink.el package
;; You can insert a new figure at point using `rnote-make-figure', edit an
;; existing figure with `rnote-edit-figure', or start a new figure from an
;; existing one with `rnote-duplicate-figure'.  This assumes you have
;; rnote installed.

;;; Code:

(defgroup rnote nil
  "Insert images in a document using rnote."
  :group 'multimedia
  :prefix "rnote-")

(defcustom rnote-fig-dir "figures"
  "Directory where the images are saved, relative to the document."
  :type 'string)

(defcustom rnote-flags-pdf (list "--on-conflict overwrite"
                                 "--output-format pdf"
                                 "--no-background"
                                 "--no-pattern")
  "List of flags to produce a pdf file with rnote."
  :type '(repeat string))

(defcustom rnote-flags-svg (list "--on-conflict overwrite"
                                 "--output-format svg"
                                   "--no-background"
                                   "--no-pattern")
  "List of flags to produce a svg file with rnote."
  :type '(repeat string))

(defcustom rnote-flags rnote-flags-pdf
  "Default list of flags for rnote."
  :type '(repeat string))

(defcustom rnote-flags-options
  (list (cons 'latex-mode rnote-flags-pdf)
        (cons 'org-mode rnote-flags-pdf)
        (cons 'markdown-mode rnote-flags-svg))
  "The command line flags used with each major and derived modes.

If the current mode is not found, `rnote-flags' is used. Note that
the flags and the insert template should match: if your template
inserts a LaTeX fragment, you should use flags that produce an
appropriate LaTeX figure, and if your template expects a svg file, the
flags for that mode should produce a svg file."
  :type '(alist :key-type symbol :value-type (repeat string)))

(defcustom rnote-process-cmnd 'rnote-process-cmnd-default
  "Function to make the shell command from the rnote file and the flags."
  :type 'function)

(define-obsolete-variable-alias
  'rnote-latex
  'rnote-insert-latex
  "2021-11-02")

(defcustom rnote-insert-latex "\n\\begin{figure}[htbp]
    \\centering
    \\includegraphics[width=\\columnwidth]{%s%s.pdf}
    \\caption{}
    \\label{fig:%s}
\\end{figure}\n"
  "LaTeX insert template."
  :type 'string)

(defcustom rnote-insert-org "#+NAME: fig:%3$s\n[[file:%1$s/%2$s.pdf]]\n"
  "Org mode insert template.

`%1$s' is replaced with the figure's folder.
`%2$s' is replaced with the figure's file name.
`%3$s' is replaced with the figure's file name without the extension.

Note that if your template expects a svg file, the corresponding
flags should produce a svg file."
  :type 'string)

(defcustom rnote-insert-md "![%3$s](%1$s/%2$s.svg)"
  "Markdown mode insert template.

`%1$s' is replaced with the figure's folder.
`%2$s' is replaced with the figure's file name.
`%3$s' is replaced with the figure's file name without the extension.

Note that if your template expects a svg file, the corresponding
flags should produce a svg file."
  :type 'string)

(defcustom rnote-insert rnote-insert-latex
  "Default insert template."
  :type 'string)

(defcustom rnote-insert-options
  (list (cons 'latex-mode rnote-insert-latex)
        (cons 'org-mode rnote-insert-org)
        (cons 'markdown-mode rnote-insert-md))
  "The insert template used with each major and derived modes.

If the current mode is not found, `rnote-insert' is used.  If you change this
variable, please make sure you also read the documentation for
`rnote-flags-options' as you may need to change that variable too."
  :type '(alist :key-type symbol :value-type string))

(defcustom rnote-temp-dir "temp/rnote"
  "Name of the temporary directory used while editing a figure."
  :type 'string)

(defvar rnote-log-buffer "*rnoty-log*"
  "Name of the buffer receiving rnote's output.")

(defun rnote--mode-value (alist default)
  "Return the value in ALIST for the current major mode, else DEFAULT.

ALIST maps major modes to values.  Modes derived from a mode in
ALIST also match."
  (let ((mode (apply #'derived-mode-p (mapcar #'car alist))))
    (if mode (cdr (assq mode alist)) default)))

(defun rnote--figure-file (name)
  "Return the path of the rnote figure NAME in the figure directory."
  (expand-file-name (concat name ".rnote") (expand-file-name rnote-fig-dir)))

(defun rnote--temp-file (name)
  "Return the temporary rnote path for figure NAME, creating the directory."
  (let ((tdir (expand-file-name rnote-temp-dir)))
    (make-directory tdir t)
    (expand-file-name (concat name ".rnote") tdir)))

(defun rnote-process-cmnd-default (file flags)
  "Make the shell command to export FILE using the string FLAGS."
  (concat "rnote-cli export doc " (shell-quote-argument file) " " flags))

(defun rnote--post-process (file)
  "Move the files exported from FILE to the image directory.

Removes the temporary directory when it is left empty."
  (let* ((tdir (file-name-directory file))
         (name (file-name-sans-extension (file-name-nondirectory file)))
         (idir (file-name-as-directory (expand-file-name rnote-fig-dir)))
         (outputs (directory-files tdir t
                                   (concat "\\`" (regexp-quote name) "\\."))))
    (make-directory idir t)
    (dolist (output outputs)
      (rename-file output (concat idir (file-name-nondirectory output)) t))
    (unless (directory-files tdir nil directory-files-no-dot-files-regexp t)
      (delete-directory tdir))
    (message "rnote: exported %s to %s" name idir)))

(defun rnote--insert-snippet (file frmt marker)
  "Insert the include snippet for FILE at MARKER using the template FRMT."
  (let ((buffer (marker-buffer marker))
        (name (file-name-sans-extension (file-name-nondirectory file))))
    (if (not (buffer-live-p buffer))
        (message "rnote: buffer for figure %s is gone, snippet not inserted" name)
      (with-current-buffer buffer
        (save-excursion
          (goto-char marker)
          (insert (format frmt rnote-fig-dir name (downcase name)))))
      (set-marker marker nil))))

(defun rnote--process (file dir flags frmt marker)
  "Export FILE with rnote and move the results to the image directory.

DIR is the directory of the document the figure belongs to.
FLAGS is the string of command line flags passed to rnote.
When MARKER is non-nil, insert the template FRMT at MARKER."
  (let ((default-directory dir))
    (call-process-shell-command (funcall rnote-process-cmnd file flags)
                                nil rnote-log-buffer)
    (rnote--post-process file)
    (when marker
      (rnote--insert-snippet file frmt marker))))

(defun rnote--launch (file &optional marker)
  "Open FILE in rnote and export it when rnote closes.

When MARKER is non-nil, insert the figure's include snippet at
MARKER after the export.  The export flags and insert template
are taken from the current buffer's major mode."
  (let ((dir default-directory)
        (flags (mapconcat #'identity
                          (rnote--mode-value rnote-flags-options rnote-flags)
                          " "))
        (frmt (and marker (rnote--mode-value rnote-insert-options rnote-insert))))
    (make-process :name "rnote"
                  :buffer (get-buffer-create rnote-log-buffer)
                  :command (list "rnote" file)
                  :stderr (get-buffer-create rnote-log-buffer)
                  :sentinel
                  (lambda (process _event)
                    (cond ((and (eq (process-status process) 'exit)
                                (zerop (process-exit-status process)))
                           (rnote--process file dir flags frmt marker))
                          ((memq (process-status process) '(exit signal))
                           (message "rnote: rnote exited abnormally, see %s"
                                    rnote-log-buffer)))))))

(defun rnote-edit-rnote (frnote)
  "Edit an existing rnote file named FRNOTE.

The file is copied to the temporary directory and copied back
over the original when rnote closes."
  (let ((file (rnote--temp-file (file-name-sans-extension
                                 (file-name-nondirectory frnote)))))
    (copy-file frnote file t)
    (rnote--launch file)))

;;; Commands
;;;###autoload
(defun rnote-make-figure (fig)
  "Make a new figure named FIG and insert it at point.

If the figure already exists, offer to edit it instead."
  (interactive "sFigure name: ")
  (when (string= fig "")
    (user-error "The figure needs a name"))
  (if (file-exists-p (rnote--figure-file fig))
      (if (y-or-n-p (format "Figure %s already exists.  Edit it instead? " fig))
          (rnote-edit-rnote (rnote--figure-file fig))
        (user-error "Figure %s already exists" fig))
    (let ((file (rnote--temp-file fig)))
      (call-process "rnote-cli" nil nil nil "create" file)
      (rnote--launch file (point-marker)))))

;;(defun rnote-make-figure (fig)
;;  "Make a new figure named FIG and insert it at point.
;;
;;If the figure already exists, offer to edit it instead."
;;  (interactive "sFigure name: ")
;;  (when (string= fig "")
;;    (user-error "The figure needs a name"))
;;  (if (file-exists-p (rnote--figure-file fig))
;;      (if (y-or-n-p (format "Figure %s already exists.  Edit it instead? " fig))
;;          (rnote-edit-rnote (rnote--figure-file fig))
;;        (user-error "Figure %s already exists" fig))
;;    (let ((file (rnote--temp-file fig)))
;;      (write-region rnote-default-file nil file)
;;      (rnote--launch file (point-marker)))))

;;;###autoload
(defun rnote-edit-figure ()
  "Edit an existing figure or a related tex file."
  (interactive)
  (let* ((fdir (file-name-as-directory (expand-file-name rnote-fig-dir)))
         (file (expand-file-name (read-file-name "Edit file: " fdir) fdir)))
    (if (string= (file-name-extension file) "rnote")
        (rnote-edit-rnote file)
      (find-file file))))

;;;###autoload
(defun rnote-duplicate-figure (frnote fig)
  "Make a new figure named FIG from the existing figure FRNOTE.

The new figure is opened in rnote and inserted at point when
rnote closes.  The original figure is left untouched."
  (interactive
   (list (read-file-name "Duplicate figure: "
                         (file-name-as-directory (expand-file-name rnote-fig-dir))
                         nil t)
         (read-string "New figure name: ")))
  (when (string= fig "")
    (user-error "The figure needs a name"))
  (when (file-exists-p (rnote--figure-file fig))
    (user-error "Figure %s already exists" fig))
  (let ((file (rnote--temp-file fig)))
    (copy-file (expand-file-name frnote) file t)
    (rnote--launch file (point-marker))))

(provide 'rnote)
;;; rnote.el ends here
