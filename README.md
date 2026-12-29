# FLIP Water
> [!IMPORTANT]
> Wultuh im thirst, also dont forget to drink water

This project is an implementation of FLIP/PIC fluid written in pure lua

The link bellow is my reference for this entire project, using his amazing video as my guide, while avoiding checking his project's source code

## How to Run
- first you need to have **[Love2D](https://love2d.org/)** installed
- then initialize a terminal at this directory and run the command bellow:
```sh
love src
```

> [!NOTE]
> I made this project use `window.getPosition()`, meaning wayland devs are shitting theirselves and ripping their spines off and are about to send continental ballistic missiles to my house for finding out the position of the window, **so run this project with the X11 video driver**
> ```sh
> SDL_VIDEODRIVER=X11 love src
> ```

## References
- [18 - How to write a FLIP water / fluid simulation running in your browser](www.youtube.com/watch?v=XmzBREkK8kY)

## Libraries used
- [GNUI - my personal UI Library](https://github.com/gn68/GNUI)
- [My Love2D Template](https://github.com/GN68/love2D-template)