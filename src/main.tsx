import ReactDOM from 'react-dom/client'
import { BrowserRouter as Router, Route, Routes } from 'react-router-dom';
import { Provider } from 'react-redux';
import { store } from './store/store';
import {Header} from './components/Header'
import {Footer} from './components/Footer'
import {HomePage} from './Pages/HomePage'
import {TitlePage} from './Pages/TitlePage'

ReactDOM.createRoot(document.getElementById('root')!).render(
    <Provider store={store}> 
      <Router>
        <Header/>
        <Routes>
          <Route path="/" element={<HomePage/>}/>
          <Route path='/title/:{titleSlug}' element={<TitlePage/>}/>
        </Routes>
        <Footer/>
      </Router>
    </Provider>
)
